#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_http::init())
        .invoke_handler(tauri::generate_handler![list_native_dir, connect_smb])
        .run(tauri::generate_context!())
        .expect("error while running VidNest desktop");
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
            path: item.file_name().to_string_lossy().into_owned(),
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
