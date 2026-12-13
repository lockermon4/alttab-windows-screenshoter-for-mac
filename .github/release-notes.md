## QuickTab 1.2.0

В 1.2.0 наведи курсор на стопку миниатюр, чтобы выбрать один из пяти последних снимков. Лупа в переключателе ищет по тексту последних 20 снимков. В редакторе доступны системный перевод (macOS 14.4+) и автоцензура. Перед отправкой проверь результат вручную. Исходник может остаться в истории, буфере обмена или на диске.

В 1.1.0 выбери «Проверить обновления…» и подтверди установку. Для 1.0.0 один раз замени приложение вручную. В 1.2.0 следующие обновления подсвечиваются звёздочкой и карточкой в меню.

In 1.2.0, hover over the preview stack to choose from up to five captures. The switcher magnifier searches text in the last 20 shots. The editor adds system translation (macOS 14.4+) and automatic redaction. Review the result before sharing. The original may remain in history, on the clipboard or on disk.

On 1.1.0, choose Check for Updates and confirm installation. On 1.0.0, replace the app manually once. Starting with 1.2.0, look for a star and a menu card when a new release is available.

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
