//go:build !windows

package main

import (
	"fmt"
	"os"
)

func showStartupError(msg string) {
	fmt.Fprintln(os.Stderr, msg)
}
