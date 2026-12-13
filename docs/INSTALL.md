# Installing Passage

## 1. Download

Get `Passage-<version>.zip` from the [latest release](https://github.com/framewright-hub/passage/releases/latest).

To check the download, compare its checksum with the SHA-256 value in the release notes:

```bash
shasum -a 256 ~/Downloads/Passage-*.zip
```

## 2. Move it to Applications

Double click the zip in Finder and drag **Passage.app** into the **Applications** folder.

## 3. First launch

Passage is free and open source and is not notarised by Apple, so macOS asks you to confirm the first launch.

1. Open Passage. macOS says it cannot verify the app. Click **Done**.
2. Open **System Settings → Privacy & Security** and scroll down to the Security section.
3. Click **Open Anyway** next to the message about Passage, then confirm with your password or Touch ID.

This is needed once. On macOS 14 you can instead hold Control, click the app in Finder and choose **Open**.

The same from the terminal, without the dialogs:

```bash
xattr -dr com.apple.quarantine /Applications/Passage.app
```

```bash
open /Applications/Passage.app
```

## 4. First steps

A setup guide opens the first time. Every step can be skipped and reopened later from **Setup** in **Settings** (the gear at the top right).

- **No papers at hand?** Choose the sample library: ten made-up papers, notes, two drafts and a reading plan. The Dashboard then offers seven things to try (press **Show**). **Remove Sample** takes all of it away again.
- **Your own library**: in **Settings → Library** add your Zotero folder, a folder of PDFs, or a folder of notes. Passage reads them and builds its index in the background; the bar at the top shows the progress. Your files are only read, never changed.
- **Quick search**: press Control + Option + Space in any app (or the shortcut you choose in Settings).

Passage keeps a small icon in the menu bar. Closing the window does not quit the app, so quick search keeps working.

## 5. Permissions

Passage works without any permission.

- **Accessibility** is asked for only if you switch on automatic paste (Settings → Citations). macOS describes this permission as control of the computer; Passage uses it to press Command + V for you after copying, nothing else.
- **Notifications** are asked for when you first give a paper a due date, for the reminder on that day.
- macOS may ask whether Passage can open the folders you choose. That is the system confirming your own choice.

## 6. Claude Desktop, ChatGPT and Codex (optional)

**Settings → AI Helper** has two buttons, **Add Passage** for Claude Desktop and for the ChatGPT app and Codex. They add a local MCP server entry to that app's own settings file, so the assistant can search your library and quote it with page numbers. Restart the assistant afterwards. **Remove** takes the entry out again. The server runs on your Mac and only answers the app that started it.

## 7. Updating

Passage checks GitHub for a new release once a day (Settings → Updates; you can switch this off). When there is one, the page shows what changed.

Releases are currently signed without a paid Apple certificate. If the in-app installer says the new version is signed differently, download the zip from the release page and replace the app in Applications; your library, index and settings stay as they are.

## 8. Uninstalling

1. Quit Passage from its menu bar icon.
2. Move **Passage.app** from Applications to the Trash.
3. To remove its data as well:

```bash
rm -rf ~/Library/Application\ Support/Passage
```

```bash
defaults delete cloud.framewright.passage
```

Your drafts are ordinary Markdown files in **Documents/Passage Drafts** (or the folder you chose) and stay until you delete them. If you used the buttons for Claude or ChatGPT, press **Remove** there before uninstalling.

## Troubleshooting

- **“Passage is damaged and can't be opened”**: the download flag is still set. Run the `xattr` command from step 3.
- **A paper is missing from search**: press **Update Library** on the Dashboard. For a scan, the first text recognition on a Mac can take about a minute.
- **Search finds nothing useful**: use a few more words about the idea, not the exact sentence. The model is trained on English.
- **Automatic paste stopped working after an update**: open System Settings → Privacy & Security → Accessibility and switch Passage off and on again.
