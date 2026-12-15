package xui

import _ "embed"

// installScript builds the pinned upstream source in a temporary directory,
// then installs only the panel binaries and unit as a separate service.
//go:embed install.sh
var installScript string

