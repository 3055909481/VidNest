//go:build windows

package main

import (
	"syscall"
	"unsafe"
)

// showStartupError 用系统消息框展示启动错误（GUI 构建无控制台，必须可见）
func showStartupError(msg string) {
	user32 := syscall.NewLazyDLL("user32.dll")
	messageBox := user32.NewProc("MessageBoxW")
	text, err := syscall.UTF16PtrFromString(msg)
	if err != nil {
		return
	}
	caption, err := syscall.UTF16PtrFromString("VidNest 启动失败")
	if err != nil {
		return
	}
	const mbIconError = 0x10
	_, _, _ = messageBox.Call(0, uintptr(unsafe.Pointer(text)), uintptr(unsafe.Pointer(caption)), mbIconError)
}
