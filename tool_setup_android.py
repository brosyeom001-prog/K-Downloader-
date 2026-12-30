"""Run after `flutter create`: sets permissions, app name and icon."""
import pathlib, re, shutil

manifest = pathlib.Path("android/app/src/main/AndroidManifest.xml")
text = manifest.read_text()
if "android.permission.INTERNET" not in text:
    perms = (
        '    <uses-permission android:name="android.permission.INTERNET"/>\n'
        '    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="29"/>\n'
    )
    text = text.replace("<application", perms + "    <application", 1)
    text = text.replace("<application", '<application android:requestLegacyExternalStorage="true"', 1)
text = re.sub(r'android:label="[^"]*"', 'android:label="K-Downloader"', text, count=1)
manifest.write_text(text)

for icon in pathlib.Path("android/app/src/main/res").glob("mipmap-*/ic_launcher.png"):
    shutil.copy("assets/icon.png", icon)
