package xui

import _ "embed"

// installScript verifies the panel and Xray archives before installing them.
//
//go:embed install.sh
var installScript string
