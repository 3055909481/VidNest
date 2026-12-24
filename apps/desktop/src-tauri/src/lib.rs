mod mpv;

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_http::init())
        .plugin(tauri_plugin_updater::Builder::new().build())
        .manage(mpv::MpvHandle(std::sync::Arc::new(mpv::MpvState::default())))
        .setup(|app| {
            mpv::attach_window_sync(app);
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            list_native_dir,
            connect_smb,
            open_url,
            mpv::mpv_probe,
            mpv::mpv_open,
            mpv::mpv_command,
            mpv::mpv_close,
            mpv::mpv_screenshot,
            mpv::mpv_add_subtitle,
            mpv::set_native_fullscreen
        ])
        .build(tauri::generate_context!())
        .expect("error while building VidNest desktop");
    app.run(|handle, event| {
        // 主窗口关闭 / 应用退出：主动结束 mpv 子进程，避免残留孤儿 mpv.exe 占用安装目录
        if let tauri::RunEvent::Exit = event {
            mpv::shutdown(handle);
        }
    });
}

/// 用系统默认浏览器打开 http/https 链接（设置页「检查更新 / 打开发布页」用）。
#[tauri::command]
fn open_url(url: String) -> Result<(), String> {
    let u = url.trim();
    if !(u.starts_with("https://") || u.starts_with("http://")) {
        return Err("只允许打开 http/https 链接".into());
    }
    #[cfg(windows)]
    let status = std::process::Command::new("cmd")
        .args(["/C", "start", "", u])
        .status();
    #[cfg(target_os = "macos")]
    let status = std::process::Command::new("open").arg(u).status();
    #[cfg(all(unix, not(target_os = "macos")))]
    let status = std::process::Command::new("xdg-open").arg(u).status();
    match status {
        Ok(s) if s.success() => Ok(()),
        Ok(_) => Err("系统浏览器启动失败".into()),
        Err(e) => Err(format!("无法打开链接：{}", e)),
    }
}

#[derive(serde::Serialize)]
struct NativeEntry {
    path: String,
    name: String,
    is_dir: bool,
    size: u64,
}

/// 原生列目录：支持本地绝对路径（D:\Movies）与 SMB UNC 路径（\\192.168.1.10\media\Movies）。
/// 浏览器沙箱无法做到，Windows 客户端通过 Tauri command 直读。
#[tauri::command]
fn list_native_dir(path: String) -> Result<Vec<NativeEntry>, String> {
    let entries = std::fs::read_dir(&path)
        .map_err(|e| format!("无法读取目录「{}」：{}。请检查路径、共享名与账号权限", path, e))?;
    let mut out = Vec::new();
    for item in entries {
        let item = match item {
            Ok(v) => v,
            Err(_) => continue, // 单个无权限条目不影响其余目录
        };
        let meta = match item.metadata() {
            Ok(v) => v,
            Err(_) => continue,
        };
        out.push(NativeEntry {
            // 完整路径：前端据此进入子目录或用 asset 协议播放本地视频
            path: item.path().to_string_lossy().into_owned(),
            name: item.file_name().to_string_lossy().into_owned(),
            is_dir: meta.is_dir(),
            size: meta.len(),
        });
    }
    Ok(out)
}

/// 建立 SMB 会话后返回 UNC 根路径。Windows 用 `net use`，凭据只在本机使用；
/// 匿名共享（无账号）时直接返回路径，由系统当前凭据访问。
#[cfg(windows)]
#[tauri::command]
fn connect_smb(
    host: String,
    share: String,
    username: String,
    password: String,
    domain: String,
) -> Result<String, String> {
    let host = host.trim().trim_start_matches('\\');
    let share = share.trim().trim_matches('\\').trim_matches('/');
    let unc = format!(r"\\{}\{}", host, share);
    if username.trim().is_empty() {
        return Ok(unc);
    }
    // 先清掉同一 UNC 的旧会话，避免「不允许一个用户使用一个以上用户名」错误
    let _ = std::process::Command::new("net")
        .args(["use", &unc, "/delete", "/y"])
        .output();
    let user = if domain.trim().is_empty() {
        username.trim().to_string()
    } else {
        format!(r"{}\{}", domain.trim(), username.trim())
    };
    let mut cmd = std::process::Command::new("net");
    cmd.arg("use").arg(&unc).arg(format!("/user:{}", user));
    if !password.is_empty() {
        cmd.arg(&password);
    }
    cmd.arg("/persistent:no");
    let out = cmd
        .output()
        .map_err(|e| format!("无法执行 net use：{}", e))?;
    if !out.status.success() {
        let msg = format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
        return Err(format!("SMB 连接失败：{}", msg.trim()));
    }
    Ok(unc)
}

#[cfg(not(windows))]
#[tauri::command]
fn connect_smb(
    host: String,
    share: String,
    _username: String,
    _password: String,
    _domain: String,
) -> Result<String, String> {
    // 非 Windows 平台用 UNC 风格挂载点（macOS/Linux 需自行挂载 SMB 到本地目录）
    Ok(format!(
        "//{}/{}",
        host.trim().trim_start_matches('\\'),
        share.trim().trim_matches('\\').trim_matches('/')
    ))
}
