#pragma once

// Internal WebKit asset loader — registers the app:// URI scheme handler.
// Called once in on_activate before loading any URI.
void shell_asset_install(void);
