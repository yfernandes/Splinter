#pragma once

// Internal C seam — registers the app:// URI scheme handler with WebKit.
// Called once in on_activate before loading any URI.
void shell_asset_install(void);
