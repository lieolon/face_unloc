FaceUnlock: installation
========================

**English** · [Русский](INSTALL.ru.md)

You need a Mac with a camera and macOS 15 or later. The recognition model is already bundled in the
app. The interface follows your system language (English or Russian); you can change it on the
Settings tab.

1. Drag FaceUnlock to the Applications folder.

   With Homebrew instead: `brew tap lieolon/tap`, `brew trust lieolon/tap`,
   `brew install --cask lieolon/tap/faceunlock`.

2. First launch. The app is signed with a developer certificate but not notarized by Apple, so macOS
   blocks it the first time. This is expected. You can allow it in one of two ways.

   Option A. Open FaceUnlock and dismiss the warning. Then open System Settings → Privacy & Security,
   scroll down, click "Open Anyway" and enter your password.

   Option B. Run in Terminal:

       xattr -dr com.apple.quarantine /Applications/FaceUnlock.app

   Then open the app as usual.

3. A face icon appears in the menu bar and the Settings window opens. Complete everything on the
   Readiness tab:
   - Camera access → "Allow".
   - Accessibility → "Allow". System Settings opens; turn FaceUnlock on there.
     If FaceUnlock was already listed from an older build, remove it with "−" and add it again.
     If the switch is on but the item in FaceUnlock is still orange, click "Restart FaceUnlock":
     macOS often applies this permission only after a restart.
   - macOS login password. The app checks that the password is correct before saving it.
   - "Launch at login".

4. Faces tab → "Add face". Look at the camera and slowly turn your head as the app prompts. You can
   add a second look (for example, with glasses) separately.

5. Test tab → "Start test". See what similarity your face gets, then turn away or show a photo of
   someone else to see how another face scores. If your face stays above the threshold (0.52 by
   default), you're all set. The threshold is on the Settings tab.

6. Lock your Mac (Ctrl+Cmd+Q). To test unlocking, step away for a couple of seconds and come back,
   press any key, or close and reopen the lid.

If something doesn't work:

    /Applications/FaceUnlock.app/Contents/MacOS/FaceUnlock --status

The event log is in ~/Library/Application Support/FaceUnlock/events.jsonl.
Clear the lockout after failed attempts: FaceUnlock --reset-lockout.

Important: this is a convenience, not Touch ID-level protection. The camera can't see depth, so a good
video of your face could in theory fool it. After a restart the first login always uses the password.
