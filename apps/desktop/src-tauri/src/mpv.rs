//! mpv 原生播放内核（Windows）：子进程 + 命名管道 JSON IPC + 独立画面窗口。
//!
//! 架构：
//! - 主窗口保持 `transparent: true`，播放时前端让 WebView 透明（`data-player="mpv"`）；
//! - mpv 由 `--force-window=yes` 创建自己的无边框窗口，本模块用 Win32 把它放在主窗口正下方并同步客户区；
//! - 前端通过 `mpv_command` / 专用命令控制播放，状态由 `observe_property` 事件经 `mpv://event` 回传。

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tauri::{AppHandle, Emitter, Manager, State};

pub const EVENT_NAME: &str = "mpv://event";
const WINDOW_TITLE: &str = "VidNestVideo";
const OBSERVED: &[(i64, &str)] = &[
    (1, "time-pos"),
    (2, "duration"),
    (3, "pause"),
    (4, "volume"),
    (5, "mute"),
    (6, "speed"),
    (7, "track-list"),
    (8, "demuxer-cache-time"),
];

#[derive(Default)]
struct MpvInner {
    child: Option<Child>,
    /// Windows Job 对象句柄：mpv 加入「宿主进程退出即终止」的 Job，
    /// 避免主窗口关闭 / 崩溃 / 被结束后残留孤儿 mpv.exe 占用安装目录
    job: Option<usize>,
    tx: Option<tokio::sync::mpsc::UnboundedSender<String>>,
    pid: Option<u32>,
    hwnd: Option<isize>,
    visible: bool,
}

#[derive(Default)]
pub struct MpvState {
    inner: Mutex<MpvInner>,
}

#[derive(Clone)]
pub struct MpvHandle(pub Arc<MpvState>);

impl Drop for MpvState {
    fn drop(&mut self) {
        if let Ok(mut g) = self.inner.lock() {
            g.tx = None;
            // 先关 Job（内核会终止 job 里的 mpv），再兜底 kill/wait 子进程
            if let Some(job) = g.job.take() {
                job::release(job);
            }
            if let Some(mut child) = g.child.take() {
                let _ = child.kill();
                let _ = child.wait();
            }
        }
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MpvProbe {
    available: bool,
    path: Option<String>,
    version: Option<String>,
    bundled: bool,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MpvOpenOptions {
    url: String,
    #[serde(default)]
    #[allow(dead_code)]
    title: String,
    #[serde(default)]
    start_sec: f64,
    #[serde(default = "default_rate")]
    rate: f64,
    #[serde(default = "default_volume")]
    volume: f64,
    #[serde(default)]
    headers: Vec<String>,
}

fn default_rate() -> f64 { 1.0 }
fn default_volume() -> f64 { 100.0 }

fn mpv_file_name() -> &'static str {
    if cfg!(windows) { "mpv.exe" } else { "mpv" }
}

/// 按优先级查找 mpv：环境变量 → 安装目录（sidecar）→ 开发目录 → 系统 PATH
fn find_mpv(app: &AppHandle) -> Option<PathBuf> {
    let mut candidates: Vec<PathBuf> = Vec::new();
    if let Ok(p) = std::env::var("VIDNEST_MPV_PATH") {
        let p = PathBuf::from(p.trim());
        if p.is_file() { return Some(p); }
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            candidates.push(dir.join(mpv_file_name()));
            candidates.push(dir.join("mpv").join(mpv_file_name()));
            candidates.push(dir.join("binaries").join(mpv_file_name()));
        }
    }
    if let Ok(res) = app.path().resource_dir() {
        candidates.push(res.join(mpv_file_name()));
        candidates.push(res.join("mpv").join(mpv_file_name()));
        candidates.push(res.join("binaries").join(mpv_file_name()));
        candidates.push(res.join("resources").join(mpv_file_name()));
    }
    if cfg!(windows) {
        if let Ok(exe) = std::env::current_exe() {
            if let Some(dir) = exe.parent() {
                candidates.push(dir.join("mpv-x86_64-pc-windows-msvc.exe"));
                candidates.push(dir.join("binaries").join("mpv-x86_64-pc-windows-msvc.exe"));
                candidates.push(dir.join("resources").join("mpv-x86_64-pc-windows-msvc.exe"));
            }
        }
        let manifest = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        candidates.push(manifest.join("binaries").join("mpv-x86_64-pc-windows-msvc.exe"));
        candidates.push(manifest.join("binaries").join("mpv.exe"));
    }
    for c in candidates {
        if c.is_file() { return Some(c); }
    }
    if let Some(paths) = std::env::var_os("PATH") {
        for dir in std::env::split_paths(&paths) {
            let p = dir.join(mpv_file_name());
            if p.is_file() { return Some(p); }
        }
    }
    None
}

fn command_hidden(exe: &PathBuf) -> Command {
    let mut cmd = Command::new(exe);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        // CREATE_NO_WINDOW：避免 GUI 程序拉起 mpv 时闪现控制台
        cmd.creation_flags(0x0800_0000);
    }
    cmd
}

fn version_of(exe: &PathBuf) -> Option<String> {
    let out = command_hidden(exe).arg("--version").output().ok()?;
    let text = String::from_utf8_lossy(&out.stdout);
    text.lines().next().map(|s| s.trim().to_string()).filter(|s| !s.is_empty())
}

#[tauri::command]
pub fn mpv_probe(app: AppHandle) -> MpvProbe {
    match find_mpv(&app) {
        Some(path) => {
            let version = version_of(&path);
            // 安装目录或开发目录下的都算内置；纯 PATH 命中的标为非内置
            let exe_dir = std::env::current_exe().ok().and_then(|e| e.parent().map(|p| p.to_path_buf()));
            let bundled = exe_dir.as_ref().map(|d| path.starts_with(d)).unwrap_or(false)
                || path.to_string_lossy().contains("binaries");
            MpvProbe {
                available: true,
                path: Some(path.to_string_lossy().into_owned()),
                version,
                bundled,
            }
        }
        None => MpvProbe { available: false, path: None, version: None, bundled: false },
    }
}

fn lock_state(state: &MpvState) -> Result<std::sync::MutexGuard<'_, MpvInner>, String> {
    state.inner.lock().map_err(|_| "mpv 状态不可用".to_string())
}

fn send_line(state: &MpvState, value: Value) -> Result<(), String> {
    let g = lock_state(state)?;
    let tx = g.tx.as_ref().ok_or_else(|| "mpv 尚未启动".to_string())?;
    tx.send(value.to_string()).map_err(|_| "mpv IPC 写入失败".to_string())
}

fn spawn_mpv(app: &AppHandle, state: &MpvState) -> Result<(Child, String), String> {
    let exe = find_mpv(app).ok_or_else(|| {
        "未找到 mpv 播放内核：请安装 Windows 版 VidNest 安装包（已内置 mpv），或设置环境变量 VIDNEST_MPV_PATH".to_string()
    })?;
    let pipe = format!(r"\\.\pipe\vidnest-mpv-{}", std::process::id());
    let args = vec![
        "--no-config".to_string(),
        "--no-terminal".to_string(),
        "--idle=yes".to_string(),
        "--force-window=yes".to_string(),
        // Windows 版 mpv 只接受 `--opt=value` 写法：拆成两个参数会让 mpv 直接退出(1)，
        // 导致 IPC 管道永不出现 → mpv_open 失败 → 播放页黑屏 00:00/00:00
        format!("--input-ipc-server={}", pipe),
        format!("--title={}", WINDOW_TITLE),
        "--no-border".to_string(),
        "--no-osc".to_string(),
        "--no-input-default-bindings".to_string(),
        "--no-input-builtin-bindings".to_string(),
        "--no-window-dragging".to_string(),
        "--focus-on=never".to_string(),
        // 禁止 mpv 在载入/切换视频时把自身窗口改回视频原始分辨率（如 1280x720）：
        // 画面窗口必须始终贴合透明主窗口，否则会缩成一块小画面、周围露出后面的其他窗口
        "--auto-window-resize=no".to_string(),
        "--hwdec=auto-safe".to_string(),
        "--vo=gpu-next".to_string(),
        "--gpu-api=d3d11".to_string(),
        "--cache=yes".to_string(),
        "--demuxer-max-bytes=160MiB".to_string(),
        "--volume=100".to_string(),
        "--msg-level=all=info".to_string(),
    ];
    let child = command_hidden(&exe)
        .args(&args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("mpv 启动失败：{}", e))?;
    // 把 mpv 放进「宿主进程退出即终止」的 Job：主窗口关闭 / 崩溃 / 被任务管理器结束后，
    // 内核会自动结束 Job 里的 mpv，不留下孤儿进程占着 mpv.exe（覆盖升级报 Error opening file for writing）
    let old_job = {
        let mut g = lock_state(state)?;
        let new_job = job::attach(child.id());
        // 注意：是整体替换 Option<usize> 字段，必须用 std::mem::replace，
        // Option::replace 会把传入值当作 T=usize（v1.26.9 因此编译失败）
        std::mem::replace(&mut g.job, new_job)
    };
    if let Some(old) = old_job {
        job::release(old);
    }
    Ok((child, pipe))
}

#[cfg(windows)]
async fn connect_pipe(app: AppHandle, state: Arc<MpvState>, pipe: String) -> Result<(), String> {
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
    use tokio::net::windows::named_pipe::ClientOptions;

    let deadline = tokio::time::Instant::now() + Duration::from_secs(6);
    let client = loop {
        match ClientOptions::new().open(&pipe) {
            Ok(c) => break c,
            Err(e) => {
                // mpv 启动后立即退出（参数错误 / 显卡驱动不支持等）时立刻报错，不再白等 6 秒超时
                if let Ok(mut g) = lock_state(&state) {
                    let exited = match g.child.as_mut() {
                        Some(child) => child.try_wait().ok().flatten(),
                        None => None,
                    };
                    if let Some(status) = exited {
                        g.child = None;
                        g.pid = None;
                        return Err(format!(
                            "mpv 启动后立即退出（{}）：请检查 mpv.exe 是否完整及显卡驱动是否支持 D3D11",
                            status
                        ));
                    }
                }
                if tokio::time::Instant::now() >= deadline {
                    return Err(format!("无法连接 mpv IPC（{}）：{}", pipe, e));
                }
                tokio::time::sleep(Duration::from_millis(60)).await;
            }
        }
    };
    let (read_half, mut write_half) = tokio::io::split(client);
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<String>();
    tokio::spawn(async move {
        while let Some(line) = rx.recv().await {
            if write_half.write_all(line.as_bytes()).await.is_err() { break; }
            if write_half.write_all(b"\n").await.is_err() { break; }
            if write_half.flush().await.is_err() { break; }
        }
    });
    {
        let mut g = lock_state(&state)?;
        g.tx = Some(tx.clone());
    }
    for (id, name) in OBSERVED {
        let _ = tx.send(json!({ "command": ["observe_property", id, name] }).to_string());
    }
    let state_for_sync = state.clone();
    tokio::spawn(async move {
        let mut lines = BufReader::new(read_half).lines();
        loop {
            match lines.next_line().await {
                Ok(Some(line)) => {
                    let line = line.trim();
                    if line.is_empty() { continue; }
                    if let Ok(v) = serde_json::from_str::<Value>(line) {
                        if let Some(ev) = v.get("event").and_then(|e| e.as_str()) {
                            // 载入完成/视频分辨率变化后，把画面窗口重新贴回主窗口客户区（防尺寸/位置漂移）
                            if matches!(ev, "file-loaded" | "video-reconfig") {
                                if let Some(win) = app.get_webview_window("main") {
                                    let st = state_for_sync.clone();
                                    let w = win.clone();
                                    let _ = app.run_on_main_thread(move || {
                                        win::sync_for_window(&w, &st);
                                    });
                                }
                            }
                            let _ = app.emit(EVENT_NAME, &v);
                        }
                    }
                }
                Ok(None) => break,
                Err(_) => break,
            }
        }
    });
    Ok(())
}

#[cfg(not(windows))]
async fn connect_pipe(_app: AppHandle, _state: Arc<MpvState>, _pipe: String) -> Result<(), String> {
    Err("mpv 播放内核仅支持 Windows 客户端".into())
}

fn kill_child(state: &MpvState) {
    if let Ok(mut g) = lock_state(state) {
        g.tx = None;
        g.pid = None;
        g.hwnd = None;
        g.visible = false;
        if let Some(job) = g.job.take() {
            job::release(job);
        }
        if let Some(mut child) = g.child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

async fn ensure_started(app: &AppHandle, state: &Arc<MpvState>) -> Result<(), String> {
    let need_start = {
        let mut g = lock_state(state)?;
        match g.child.as_mut() {
            Some(child) => match child.try_wait() {
                Ok(Some(_)) | Err(_) => {
                    g.child = None;
                    if let Some(job) = g.job.take() {
                        job::release(job);
                    }
                    g.tx = None;
                    g.pid = None;
                    g.hwnd = None;
                    g.visible = false;
                    true
                }
                Ok(None) => false,
            },
            None => true,
        }
    };
    if !need_start { return Ok(()); }
    let (child, pipe) = spawn_mpv(app, state)?;
    let pid = child.id();
    {
        let mut g = lock_state(state)?;
        g.child = Some(child);
        g.pid = Some(pid);
        g.hwnd = None;
        g.visible = false;
    }
    connect_pipe(app.clone(), state.clone(), pipe).await?;
    Ok(())
}

// ------------------------ 子进程随宿主退出（Windows Job Object） ------------------------

/// mpv 是独立子进程，只靠 Rust 的 Drop 兜不住异常退出（主窗口关闭 / 崩溃 / 被强杀时
/// 析构不一定执行，之前就留下过孤儿 mpv.exe 占着安装目录，导致覆盖升级报
/// "Error opening file for writing: D:\Program Files\VidNest\mpv.exe"）。
/// 给 mpv 套一个 JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE 的 Job：宿主进程一结束
/// （内核清空句柄表），系统会自动终止 Job 里的所有进程，不依赖任何析构代码。
#[cfg(windows)]
mod job {
    use std::ffi::c_void;

    type HANDLE = *mut c_void;

    const JOB_OBJECT_EXTENDED_LIMIT_INFORMATION: u32 = 9;
    const JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE: u32 = 0x2000;
    const PROCESS_SET_QUOTA: u32 = 0x0100;
    const PROCESS_TERMINATE: u32 = 0x0001;

    #[repr(C)]
    struct BasicLimitInformation {
        per_process_user_time_limit: i64,
        per_job_user_time_limit: i64,
        limit_flags: u32,
        minimum_working_set_size: usize,
        maximum_working_set_size: usize,
        active_process_limit: u32,
        affinity: usize,
        priority_class: u32,
        scheduling_class: u32,
    }

    #[repr(C)]
    struct IoCounters {
        read_operation_count: u64,
        write_operation_count: u64,
        other_operation_count: u64,
        read_transfer_count: u64,
        write_transfer_count: u64,
        other_transfer_count: u64,
    }

    #[repr(C)]
    struct ExtendedLimitInformation {
        basic_limit_information: BasicLimitInformation,
        io_info: IoCounters,
        process_memory_limit: usize,
        job_memory_limit: usize,
        peak_process_memory_used: usize,
        peak_job_memory_used: usize,
    }

    #[link(name = "kernel32")]
    extern "system" {
        fn CreateJobObjectW(attrs: *mut c_void, name: *const u16) -> HANDLE;
        fn SetInformationJobObject(job: HANDLE, class: u32, info: *const c_void, len: u32) -> i32;
        fn AssignProcessToJobObject(job: HANDLE, process: HANDLE) -> i32;
        fn OpenProcess(access: u32, inherit: i32, pid: u32) -> HANDLE;
        fn CloseHandle(handle: HANDLE) -> i32;
    }

    /// 创建「句柄关闭即杀掉进程」的 Job 并把 pid 加入；成功返回 Job 句柄，失败返回 None（回退常规清理）
    pub fn attach(pid: u32) -> Option<usize> {
        unsafe {
            let job = CreateJobObjectW(std::ptr::null_mut(), std::ptr::null());
            if job.is_null() {
                return None;
            }
            let info = ExtendedLimitInformation {
                basic_limit_information: BasicLimitInformation {
                    per_process_user_time_limit: 0,
                    per_job_user_time_limit: 0,
                    limit_flags: JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
                    minimum_working_set_size: 0,
                    maximum_working_set_size: 0,
                    active_process_limit: 0,
                    affinity: 0,
                    priority_class: 0,
                    scheduling_class: 0,
                },
                io_info: IoCounters {
                    read_operation_count: 0,
                    write_operation_count: 0,
                    other_operation_count: 0,
                    read_transfer_count: 0,
                    write_transfer_count: 0,
                    other_transfer_count: 0,
                },
                process_memory_limit: 0,
                job_memory_limit: 0,
                peak_process_memory_used: 0,
                peak_job_memory_used: 0,
            };
            let set_ok = SetInformationJobObject(
                job,
                JOB_OBJECT_EXTENDED_LIMIT_INFORMATION,
                &info as *const ExtendedLimitInformation as *const c_void,
                std::mem::size_of::<ExtendedLimitInformation>() as u32,
            );
            if set_ok == 0 {
                CloseHandle(job);
                return None;
            }
            let process = OpenProcess(PROCESS_SET_QUOTA | PROCESS_TERMINATE, 0, pid);
            if process.is_null() {
                CloseHandle(job);
                return None;
            }
            let assign_ok = AssignProcessToJobObject(job, process);
            CloseHandle(process);
            if assign_ok == 0 {
                CloseHandle(job);
                return None;
            }
            Some(job as usize)
        }
    }

    /// 关闭 Job 句柄：KILL_ON_JOB_CLOSE 会让 Job 里的 mpv 一起结束
    pub fn release(job: usize) {
        if job != 0 {
            unsafe {
                CloseHandle(job as HANDLE);
            }
        }
    }
}

#[cfg(not(windows))]
mod job {
    pub fn attach(_pid: u32) -> Option<usize> {
        None
    }
    pub fn release(_job: usize) {}
}

/// 应用退出前主动结束 mpv 子进程（Tauri 事件循环退出时不一定执行 Drop，这里兜底清理）
pub fn shutdown(app: &AppHandle) {
    if let Some(state) = app.try_state::<MpvHandle>() {
        kill_child(&state.0);
    }
}

// ------------------------------ Win32 窗口管理 ------------------------------

#[cfg(windows)]
mod win {
    use super::*;
    use windows::core::BOOL;
    use windows::Win32::Foundation::{HWND, LPARAM, POINT, RECT};
    use windows::Win32::Graphics::Gdi::ClientToScreen;
    use windows::Win32::UI::WindowsAndMessaging::{
        EnumWindows, GetClientRect, GetWindowLongPtrW, GetWindowThreadProcessId, IsWindowVisible,
        SetWindowLongPtrW, SetWindowPos, ShowWindow, GWL_EXSTYLE, SWP_NOACTIVATE, SWP_SHOWWINDOW,
        SW_HIDE, SW_SHOWNOACTIVATE, WS_EX_APPWINDOW, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW,
    };

    pub fn hwnd_from(raw: isize) -> HWND {
        HWND(raw as *mut core::ffi::c_void)
    }

    struct EnumCtx { pid: u32, found: Option<isize> }

    unsafe extern "system" fn enum_proc(hwnd: HWND, lparam: LPARAM) -> BOOL {
        let ctx = &mut *(lparam.0 as *mut EnumCtx);
        let mut pid = 0u32;
        GetWindowThreadProcessId(hwnd, Some(&mut pid));
        if pid == ctx.pid && IsWindowVisible(hwnd).as_bool() {
            ctx.found = Some(hwnd.0 as isize);
            return BOOL(0);
        }
        BOOL(1)
    }

    pub fn find_window_by_pid(pid: u32) -> Option<isize> {
        let mut ctx = EnumCtx { pid, found: None };
        unsafe {
            let _ = EnumWindows(Some(enum_proc), LPARAM(&mut ctx as *mut EnumCtx as isize));
        }
        ctx.found
    }

    /// 隐藏任务栏图标并禁止 mpv 窗口抢焦点
    pub fn setup_mpv_window(hwnd_raw: isize) {
        let hwnd = hwnd_from(hwnd_raw);
        unsafe {
            let ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
            let add = (WS_EX_TOOLWINDOW.0 | WS_EX_NOACTIVATE.0) as isize;
            let remove = WS_EX_APPWINDOW.0 as isize;
            SetWindowLongPtrW(hwnd, GWL_EXSTYLE, (ex | add) & !remove);
        }
    }

    /// 把 mpv 窗口精确放到主窗口客户区正下方（透明 WebView 之下）
    pub fn sync_bounds(win_hwnd_raw: isize, state: &MpvState) {
        let (mpv_raw, visible) = match lock_state(state) {
            Ok(g) => (g.hwnd, g.visible),
            Err(_) => return,
        };
        if !visible { return; }
        let mpv_raw = match mpv_raw { Some(h) if h != 0 => h, _ => return };
        let parent = hwnd_from(win_hwnd_raw);
        let mpv = hwnd_from(mpv_raw);
        unsafe {
            let mut rect = RECT::default();
            if GetClientRect(parent, &mut rect).is_err() { return; }
            let w = (rect.right - rect.left).max(1);
            let h = (rect.bottom - rect.top).max(1);
            let mut pt = POINT { x: 0, y: 0 };
            let _ = ClientToScreen(parent, &mut pt);
            let _ = ShowWindow(mpv, SW_SHOWNOACTIVATE);
            let _ = SetWindowPos(mpv, Some(parent), pt.x, pt.y, w, h, SWP_NOACTIVATE | SWP_SHOWWINDOW);
        }
    }

    pub fn hide_window(state: &MpvState) {
        let h = lock_state(state).ok().and_then(|g| g.hwnd);
        if let Some(raw) = h {
            unsafe { let _ = ShowWindow(hwnd_from(raw), SW_HIDE); }
        }
    }

    pub fn sync_for_window(win: &tauri::WebviewWindow, state: &MpvState) {
        if !lock_state(state).map(|g| g.visible).unwrap_or(false) { return; }
        if win.is_minimized().unwrap_or(false) {
            hide_window(state);
            return;
        }
        if let Ok(h) = win.hwnd() {
            sync_bounds(h.0 as isize, state);
        }
    }
}

#[cfg(windows)]
pub fn attach_window_sync(app: &mut tauri::App) {
    use tauri::WindowEvent;
    if let Some(win) = app.get_webview_window("main") {
        let state = app.state::<MpvHandle>().0.clone();
        let win_for_cb = win.clone();
        win.on_window_event(move |event| {
            let relevant = matches!(
                event,
                WindowEvent::Resized(_) | WindowEvent::Moved(_) | WindowEvent::Focused(_)
                    | WindowEvent::ScaleFactorChanged { .. }
            );
            if !relevant { return; }
            let st = state.clone();
            let w = win_for_cb.clone();
            let app_handle = w.app_handle().clone();
            let app_for_retry = app_handle.clone();
            let st_retry = state.clone();
            let w_retry = win_for_cb.clone();
            let _ = app_handle.run_on_main_thread(move || {
                win::sync_for_window(&w, &st);
            });
            // 全屏 / 最大化动画结束后的二次对齐，避免残影或偏移
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(180));
                let st3 = st_retry.clone();
                let w3 = w_retry.clone();
                let _ = app_for_retry.run_on_main_thread(move || {
                    win::sync_for_window(&w3, &st3);
                });
            });
        });
    }
}

#[cfg(not(windows))]
pub fn attach_window_sync(_app: &mut tauri::App) {}

// ------------------------------ Tauri 命令 ------------------------------

#[tauri::command]
pub async fn mpv_open(
    app: AppHandle,
    window: tauri::WebviewWindow,
    state: State<'_, MpvHandle>,
    opts: MpvOpenOptions,
) -> Result<(), String> {
    let url = opts.url.trim().to_string();
    if url.is_empty() { return Err("视频地址为空".into()); }
    let st = state.0.clone();
    ensure_started(&app, &st).await?;
    let pid = lock_state(&st)?.pid.ok_or_else(|| "mpv 进程未启动".to_string())?;

    // 先尽量在加载前找到 mpv 画面窗口（--force-window 启动即创建），
    // 放到透明主窗口正下方并显示，避免窗口以默认位置闪现到前台。
    let mut placed = false;
    for _ in 0..14 {
        if let Some(h) = win::find_window_by_pid(pid) {
            win::setup_mpv_window(h);
            {
                let mut g = lock_state(&st)?;
                g.hwnd = Some(h);
                g.visible = true;
            }
            win::sync_for_window(&window, &st);
            placed = true;
            break;
        }
        tokio::time::sleep(Duration::from_millis(40)).await;
    }

    // 每次打开前重置可变属性，避免上一条视频的延迟/倍速残留
    let headers = opts.headers.join(",");
    let _ = send_line(&st, json!({ "command": ["set_property", "http-header-fields", headers] }));
    let _ = send_line(&st, json!({ "command": ["set_property", "volume", opts.volume.clamp(0.0, 130.0)] }));
    let _ = send_line(&st, json!({ "command": ["set_property", "speed", if opts.rate > 0.0 { opts.rate } else { 1.0 }] }));
    let _ = send_line(&st, json!({ "command": ["set_property", "mute", false] }));
    let _ = send_line(&st, json!({ "command": ["set_property", "sub-delay", 0.0] }));
    let _ = send_line(&st, json!({ "command": ["set_property", "audio-delay", 0.0] }));
    let _ = send_line(&st, json!({ "command": ["set_property", "panscan", 0.0] }));
    let _ = send_line(&st, json!({ "command": ["set_property", "keepaspect", true] }));
    let _ = send_line(&st, json!({ "command": ["set_property", "video-aspect-override", -1] }));
    let _ = send_line(&st, json!({ "command": ["set_property", "pause", false] }));

    let mut load = vec![Value::String("loadfile".into()), Value::String(url), Value::String("replace".into())];
    if opts.start_sec > 0.5 {
        // loadfile <url> <flags> <index> <options>：第 3 个参数是列表插入位置(-1)，
        // start=... 必须放第 4 个参数；放第 3 个会被 mpv 判为 invalid parameter 而不播放
        load.push(Value::from(-1));
        load.push(Value::String(format!("start={:.3}", opts.start_sec)));
    }
    send_line(&st, json!({ "command": load }))?;

    if !placed {
        for _ in 0..60 {
            if let Some(h) = win::find_window_by_pid(pid) {
                win::setup_mpv_window(h);
                {
                    let mut g = lock_state(&st)?;
                    g.hwnd = Some(h);
                    g.visible = true;
                }
                win::sync_for_window(&window, &st);
                placed = true;
                break;
            }
            tokio::time::sleep(Duration::from_millis(70)).await;
        }
    }
    if !placed {
        let _ = send_line(&st, json!({ "command": ["stop"] }));
        kill_child(&st);
        return Err("mpv 画面窗口创建超时（可能是显卡驱动不支持 D3D11 或 --vo=gpu-next）".into());
    }
    Ok(())
}

#[tauri::command]
pub fn mpv_command(state: State<'_, MpvHandle>, args: Vec<Value>) -> Result<(), String> {
    if args.is_empty() { return Err("mpv 命令为空".into()); }
    send_line(&state.0, json!({ "command": args }))
}

#[tauri::command]
pub fn mpv_close(state: State<'_, MpvHandle>) -> Result<(), String> {
    let st = &state.0;
    let _ = send_line(st, json!({ "command": ["stop"] }));
    let _ = send_line(st, json!({ "command": ["set_property", "pause", true] }));
    if let Ok(mut g) = lock_state(st) {
        g.visible = false;
    }
    #[cfg(windows)]
    win::hide_window(st);
    Ok(())
}

#[tauri::command]
pub async fn mpv_screenshot(app: AppHandle, state: State<'_, MpvHandle>) -> Result<String, String> {
    let dir = app.path().picture_dir().unwrap_or_else(|_| std::env::temp_dir()).join("VidNest");
    std::fs::create_dir_all(&dir).map_err(|e| format!("无法创建截图目录：{}", e))?;
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let path = dir.join(format!("vidnest-{}.png", secs));
    let path_str = path.to_string_lossy().into_owned();
    send_line(&state.0, json!({ "command": ["screenshot-to-file", path_str, "subtitles"] }))?;
    for _ in 0..25 {
        if path.is_file() { return Ok(path_str); }
        tokio::time::sleep(Duration::from_millis(80)).await;
    }
    if path.is_file() { Ok(path_str) } else { Err("截图未能写入（请确认 mpv 正在播放画面）".into()) }
}

#[tauri::command]
pub fn mpv_add_subtitle(
    state: State<'_, MpvHandle>,
    text: String,
    label: String,
) -> Result<(), String> {
    if text.trim().is_empty() { return Err("字幕内容为空".into()); }
    let dir = std::env::temp_dir().join("vidnest-subs");
    std::fs::create_dir_all(&dir).map_err(|e| format!("无法创建字幕缓存目录：{}", e))?;
    let ms = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(0);
    let path = dir.join(format!("sub-{}.vtt", ms));
    let body = if text.trim_start().starts_with("WEBVTT") {
        text
    } else {
        format!("WEBVTT\n\n{}", text)
    };
    std::fs::write(&path, body).map_err(|e| format!("写入字幕临时文件失败：{}", e))?;
    let path_str = path.to_string_lossy().into_owned();
    let label = if label.trim().is_empty() { "外挂字幕".to_string() } else { label.trim().to_string() };
    send_line(&state.0, json!({ "command": ["sub-add", path_str, "select", label] }))
}

#[tauri::command]
pub fn set_native_fullscreen(window: tauri::WebviewWindow, fullscreen: bool) -> Result<(), String> {
    window.set_fullscreen(fullscreen).map_err(|e| format!("切换全屏失败：{}", e))
}
