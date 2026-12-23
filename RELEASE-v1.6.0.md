## 🚀 Chart Trading Manager v1.6.0

**Auto Save & Restore** remembers your EA Board settings across timeframe changes and MT5 restarts. Switch symbols and return to pick up where you left off.

### ✨ New Features
- Automatically saves settings when you finish editing a field or change a Board control.
- Keeps separate settings for each **trading account, broker server, symbol, and Magic Number**. All timeframes for the same setup share those settings.
- Adds a **Reset** button. Click it twice within 5 seconds to restore Board defaults and clear the current preview. Your active trade management plan stays intact.

### 💾 Saved Settings
- **Risk** — Percentage or account currency mode and the risk limit.
- **Trade management** — Breakeven On/Off, target count (1–4), and Close % for each TP.
- **Fixed TP/SL Ratio** — On/Off and individual R multiples for TP1–TP4.
- **Appearance** — Board Scale, Auto Fit, and collapsed or expanded state.

### 🎨 Improvements
- Adds more space between the Reset and Collapse (−) buttons.
- Checks saved settings before loading them and displays a warning if the file is invalid.

### 🐛 Bug Fixes
- Fixes Board fields reverting to default values after a timeframe change or MT5 restart.
- Keeps the displayed risk mode in sync with the mode used for lot size calculations.

### 🔄 Compatibility & Upgrade Notes
- Preserves all 6 order types, risk calculations, order execution, Breakeven, Multi-TP, Partial Close, and Fixed TP/SL Ratio logic.
- Remains compatible with existing saved trade plans.
- Clears unsubmitted order previews, including Entry, SL, and TP lines, when the EA reinitializes.
- Board Scale and Auto Fit preferences from v1.5.0 do not migrate automatically. Set them once in v1.6.0 to save your preferences.
