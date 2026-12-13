## QuickTab 1.1.0

**Переход с 1.0.0** — выйди из QuickTab, скачай `QuickTab.zip`, распакуй и замени QuickTab в «Программах». С версии 1.1.0 приложение само проверяет подписанные обновления и предлагает установку.

- Наведение выбирает окно, крестик и `⌘W` закрывают его.
- В переключателе появилась история последних 20 снимков. Включая снимки из буфера, они сохраняются локально. Очистить или отключить историю можно в меню «Скриншоты».
- Клик по миниатюре открывает редактор с масштабированием, размытием, двумя ластиками, сканированием QR и оформлением. Можно открыть файл или изображение из буфера.

**Upgrading from 1.0.0** — quit QuickTab, download and unzip `QuickTab.zip`, then replace the app in Applications. Starting with 1.1.0, QuickTab checks for signed updates and prompts before installing.

- Hover to select a window. Click × or press `⌘W` to close it.
- Reopen the last 20 screenshots in the switcher. History includes clipboard-only shots and is stored locally. Clear or disable it in the Screenshots menu.
- Edit captures, files or clipboard images with zoom, blur, erasers, QR recognition and frames.

## Install / Установка
1. Download `QuickTab.zip` below, unzip, move `QuickTab.app` to /Applications.
2. The app is not notarized. Remove the quarantine flag:
   ```bash
   xattr -dr com.apple.quarantine /Applications/QuickTab.app
   ```
   or open it, then System Settings → Privacy & Security → **Open Anyway**.
3. **Accessibility** is required (window switching, hotkeys). **Screen Recording** is optional: without it you get the switcher with app icons and window titles; with it you also get screenshots and window previews. On first launch the **Set up QuickTab** window walks you through both, then **Restart QuickTab**; reopen it via **Permissions…** in the menu. If QuickTab isn't listed in System Settings, add it with **+**.
   Нужны «Универсальный доступ» и «Запись экрана»: при первом запуске их по очереди проведёт окно «Настройка QuickTab» (снова — меню «Разрешения…»).

Если раньше стояла версия с id `local.quicktab`, выдай разрешения заново (id приложения сменился).
Updates keep permissions: all release builds are signed with the same certificate.

Requires macOS 13+, screenshots and previews macOS 14+.
