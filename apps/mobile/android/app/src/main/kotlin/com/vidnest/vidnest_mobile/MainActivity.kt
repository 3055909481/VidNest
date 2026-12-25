package com.vidnest.vidnest_mobile

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

/**
 * 应用内更新平台通道（vidnest/updater）：缓存目录、安装权限、APK 包名/版本/签名指纹校验、
 * 通过 FileProvider 拉起系统安装器（保留应用私有数据）。
 */
class MainActivity : FlutterActivity() {
    private val channelName = "vidnest/updater"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "cacheDir" -> result.success(cacheDir.absolutePath)
                    "filesDir" -> result.success(filesDir.absolutePath)
                    "canRequestPackageInstalls" -> result.success(
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) packageManager.canRequestPackageInstalls() else true
                    )
                    "openInstallPermissionSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName")
                                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                        }
                        result.success(null)
                    }
                    "verifyApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        val expectedPackage = call.argument<String>("expectedPackage") ?: ""
                        val expectedCode = call.argument<Int>("expectedVersionCode") ?: 0
                        val expectedSigner = call.argument<String>("expectedSignerSha256") ?: ""
                        val err = verifyApk(path, expectedPackage, expectedCode, expectedSigner)
                        if (err == null) result.success(null) else result.error("verify_failed", err, null)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        installApk(path)
                        result.success(null)
                    }
                    "showSoftKeyboard" -> {
                        // TV 遥控器常被系统识别为物理键盘，默认 SHOW_IMPLICIT 不弹屏幕键盘；使用 SHOW_FORCED 强弹。
                        // 直接对 FlutterView 调用，showSoftInput 返回 false 时回退 toggleSoftInput，并在仍未弹出时延迟补弹（绝不把已弹出的键盘关掉）。
                        val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
                        val target = findFlutterView(window.decorView) ?: window.currentFocus ?: window.decorView
                        val showOnce = {
                            try {
                                if (!target.hasFocus()) target.requestFocus()
                                val shown = imm.showSoftInput(target, InputMethodManager.SHOW_FORCED)
                                if (!shown && !isImeShown(imm)) {
                                    imm.toggleSoftInput(InputMethodManager.SHOW_FORCED, 0)
                                }
                            } catch (_: Exception) {
                                try { imm.toggleSoftInput(InputMethodManager.SHOW_FORCED, 0) } catch (_: Exception) {}
                            }
                        }
                        target.post { showOnce() }
                        target.postDelayed({ if (!isImeShown(imm)) showOnce() }, 250)
                        target.postDelayed({ if (!isImeShown(imm)) showOnce() }, 650)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("update_failed", e.message ?: "更新操作失败", null)
            }
        }
    }

    private fun isImeShown(imm: InputMethodManager): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.decorView.rootWindowInsets?.isVisible(android.view.WindowInsets.Type.ime()) == true
        } else {
            imm.isAcceptingText
        }

    private fun findFlutterView(view: android.view.View): android.view.View? {
        if (view.javaClass.name == "io.flutter.embedding.android.FlutterView") return view
        if (view is android.view.ViewGroup) {
            for (i in 0 until view.childCount) {
                val f = findFlutterView(view.getChildAt(i))
                if (f != null) return f
            }
        }
        return null
    }

    private fun verifyApk(path: String, expectedPackage: String, expectedCode: Int, expectedSigner: String): String? {
        val f = File(path)
        if (!f.isFile) return "更新包文件不存在"
        val pm = packageManager
        val flag = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            @Suppress("DEPRECATION")
            PackageManager.GET_SIGNATURES
        }
        val info = try { pm.getPackageArchiveInfo(path, flag) } catch (e: Exception) { null } ?: return "无法解析更新包"
        if (expectedPackage.isNotEmpty() && info.packageName != expectedPackage) return "更新包应用标识不匹配"
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
        // split-per-abi 会在基础 versionCode 之上叠加 ABI 偏移，因此这里只校验不低于清单基础版本
        if (expectedCode > 0 && code < expectedCode.toLong()) return "更新包版本号低于预期"
        if (expectedSigner.isNotEmpty()) {
            val certs: List<ByteArray> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val si = info.signingInfo
                if (si == null) emptyList() else if (si.hasMultipleSigners()) {
                    si.apkContentsSigners.map { it.toByteArray() }
                } else {
                    si.signingCertificateHistory?.map { it.toByteArray() } ?: emptyList()
                }
            } else {
                @Suppress("DEPRECATION")
                info.signatures?.map { it.toByteArray() } ?: emptyList()
            }
            val cert = certs.firstOrNull() ?: return "更新包缺少签名信息"
            val md = MessageDigest.getInstance("SHA-256").digest(cert)
            val actual = md.joinToString("") { "%02x".format(it) }
            if (!actual.equals(expectedSigner.lowercase(), ignoreCase = true)) {
                return "更新包签名与官方版本不一致，已拒绝安装"
            }
        }
        return null
    }

    private fun installApk(path: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            throw IllegalStateException("请先允许本应用「安装未知应用」")
        }
        val f = File(path)
        if (!f.isFile) throw IllegalStateException("更新包文件不存在")
        val uri: Uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", f)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
