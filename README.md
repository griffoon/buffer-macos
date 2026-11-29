<p align="center"><img src="docs/buffer-icon.png" alt="Buffer app icon" width="112"></p>

# Buffer

A clipboard history for macOS. Open a quick picker next to the text caret, then pick an earlier copy and paste it into the app you were using.

[Download for macOS](../../releases/latest/download/Buffer-macOS.zip) · [Releases](../../releases) · [Русский](#русский)

## Install

1. Download **Buffer-macOS.zip**, unzip it, and move **Buffer.app** to **Applications**. The universal build supports Apple silicon and Intel Macs running macOS 14 or later. Liquid Glass is available on macOS 26 and later.
2. Open Buffer. Its clipboard icon appears in the menu bar. The GitHub build uses an ad hoc signature and macOS may block the first launch. If you trust the download and macOS offers **Open Anyway**, you can use it in **System Settings → Privacy & Security**. If macOS reports that the app is damaged, download a fresh copy from GitHub Releases and compare its SHA-256 checksum to `SHA256SUMS.txt` from the same release. [Apple’s first-launch instructions](https://support.apple.com/en-us/102445)
3. Enable Buffer in **System Settings → Privacy & Security → Accessibility** for automatic paste and caret positioning where the editor exposes it. If macOS still shows an older Buffer entry after an update, remove that entry and add **Buffer.app** from **Applications**.

## Use

| Action | Shortcut or control |
| --- | --- |
| Open the quick picker | ⇧⌘V. If occupied, Buffer tries ⌥⇧⌘V and shows the active shortcut in its menu. |
| Pick an earlier item | Arrow keys or Tab. The most recent item starts selected. |
| Paste into the previous app | Return or one click on the item |
| Copy the selected item | ⌘Return |
| Preview a long clip | Hover over its row in the quick picker |
| Search, filter, or pin items | Open **History** in the picker or **Open history** in the menu bar |
| Change retention or exclude an app | Open the gear in **History** |

Buffer keeps plain and formatted text, links, images and screenshots, and file references. File references point to the original files. History defaults to 30 days. Pinned items survive automatic cleanup. In editors that expose caret bounds, the picker opens next to the insertion point. Otherwise it opens by the edge of the active window or screen.

History is saved locally in `~/Library/Application Support/Srez`. Use **Pause capture** or the app exclusion list to control recording. Clipboard data stays on the Mac. Buffer contacts GitHub to check for updates if automatic checks are enabled. Use the clipboard menu to check manually, turn on automatic installation, open the GitHub project, or switch to Russian.

## Build from source

Use Xcode or its command-line tools with the macOS 26 SDK or later. Run `./build.sh` from this repository and open `build/Buffer.app`.

For a GitHub release, run `Tools/package-release.sh` with `BUFFER_REPOSITORY=owner/repo` and `BUFFER_SPARKLE_DIR` pointing to an extracted Sparkle 2.10.1 distribution. The default build uses an ad hoc signature. To notarize through Apple, also set `BUFFER_DEVELOPER_ID` to a Developer ID Application identity in Keychain and `BUFFER_NOTARY_PROFILE` to a profile saved with `xcrun notarytool store-credentials`. [Apple’s notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

The script verifies the app inside the final ZIP and signs the ZIP and update feed for [Sparkle](https://sparkle-project.org/) with the Keychain key under `BUFFER_SPARKLE_ACCOUNT` (default `buffer-macos-updates`). When notarization is configured, it also attaches and verifies the Apple ticket. Publish the ZIP, appcast, and SHA-256 checksums on the release whose tag matches the app version.

## License

Buffer is released under the [MIT License](LICENSE). The bundled Sparkle framework carries its own license in the app bundle.

---

## Русский

«Буфер» сохраняет историю буфера обмена на Mac. Вызовите компактное меню рядом с кареткой, выберите нужную запись и вставьте её в приложение, в котором работали.

[Скачать для macOS](../../releases/latest/download/Buffer-macOS.zip) · [Релизы](../../releases) · [English](#buffer)

### Установка

1. Скачайте **Buffer-macOS.zip**, распакуйте и перенесите **Buffer.app** в **Программы**. Одна сборка подходит для Mac на Apple silicon и Intel с macOS 14 или новее. Liquid Glass доступен с macOS 26.
2. Запустите «Буфер». В строке меню появится значок буфера обмена. У сборки с GitHub локальная подпись, поэтому macOS может заблокировать первый запуск. Если вы доверяете загрузке и macOS предлагает **Всё равно открыть**, воспользуйтесь этой кнопкой в разделе **Системные настройки → Конфиденциальность и безопасность**. Если macOS сообщает, что приложение повреждено, скачайте ZIP заново с GitHub Releases и сверьте его контрольную сумму с `SHA256SUMS.txt` из того же релиза. [Инструкция Apple](https://support.apple.com/ru-ru/102445)
3. Включите **Системные настройки → Конфиденциальность и безопасность → Универсальный доступ → Buffer** для автоматической вставки и определения каретки в редакторах, которые сообщают её положение. Если macOS после обновления показывает старую запись, удалите её и добавьте **Buffer.app** из **Программ**.
4. Для русского интерфейса выберите **Language → Русский** в меню «Буфера».

### Как пользоваться

| Действие | Клавиши или кнопка |
| --- | --- |
| Вызвать компактное меню | ⇧⌘V. Если сочетание занято, «Буфер» пробует ⌥⇧⌘V и показывает активное сочетание в меню. |
| Выбрать запись | Стрелки или Tab. При открытии выбрана последняя запись. |
| Вставить в предыдущее приложение | Enter или один клик по записи |
| Скопировать выбранное | ⌘Enter |
| Посмотреть длинную запись | Наведите курсор на строку в компактном меню |
| Найти, отфильтровать или закрепить запись | Откройте **Историю** из компактного меню или строки меню |
| Изменить срок хранения или исключить приложение | Нажмите шестерёнку в **Истории** |

«Буфер» хранит простой и форматированный текст, ссылки, картинки, скриншоты и ссылки на исходные файлы. По умолчанию история хранится 30 дней. Закреплённые записи сохраняются при автоочистке. Если редактор сообщает координаты каретки, компактное меню появляется рядом с ней. В остальных случаях оно открывается у края активного окна или экрана.

История хранится на Mac в `~/Library/Application Support/Srez`. Запись можно приостановить или отключить для отдельных приложений. Данные буфера обмена остаются на компьютере. При включённой проверке обновлений «Буфер» обращается к GitHub. В меню можно проверить обновления вручную, включить автоматическую установку и открыть проект на GitHub.

### Сборка и лицензия

Установите Xcode или его инструменты командной строки с macOS 26 SDK или новее. Выполните `./build.sh` и откройте `build/Buffer.app`. Скрипт релиза подписывает архив и список обновлений для Sparkle. Для проверки сборки Apple можно дополнительно указать сертификат Developer ID Application и профиль для отправки. [Инструкция по выпуску](#build-from-source)

Код «Буфера» распространяется по [лицензии MIT](LICENSE). Лицензия Sparkle находится внутри приложения.
