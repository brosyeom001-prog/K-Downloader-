# K-Downloader 1.2.0

Copyright (c) 2026 YEOM BROS

## Build the APK with GitHub
1. Create a GitHub repository and upload `k-downloader.zip`.
2. Add `.github/workflows/build.yml` (from this zip) if it is not there.
3. Settings > Secrets and variables > Actions > Variables: add
   `SERVER_URL` = `https://<your server>`.
4. Actions tab > "Build APK". Download `K-Downloader-apk`, unzip, install.

## Server (platforms, profiles, admin)
Deploy the `server` folder to any host that runs a Dockerfile, over HTTPS.

| Setting | Purpose |
|---|---|
| `ADMIN_PASSWORD` | Required. Long password for `https://<server>/admin` (user `admin`). |
| `CONFIG_FILE` | Path on a persistent disk, so admin settings survive restarts. |
| `COOKIES_FILE` | Optional cookies.txt from a logged-in browser. Needed for Instagram profiles and stories, and some Douyin / Kuaishou content. |
| `MAX_ITEMS` | Most posts listed from one profile (default 100). |

Platforms: Instagram, Pinterest, Douyin, Kuaishou, Kuaikaw (kuaikaw.cn),
WeTV (wetv.vip), TikTok. The admin page turns each on or off.

## Profiles
Paste a profile, stories or playlist link. The app lists the posts; tick the
ones you want or tap "Select all", then "Download". Videos download one after
another at the best quality, with a Stop button.

## No watermark
The server only offers copies that are not marked as watermarked, and asks
Douyin for its clean copy. If a post only has a watermarked copy, the app says
so instead of saving it. Watermark-free results depend on each site.

## Limits
- Paid / VIP episodes and DRM-protected streams (common on WeTV and Kuaikaw)
  are not supported and are not bypassed. Free, public videos only.
- Private posts and photos are not supported.
- Sites change often: redeploy the server to get the newest yt-dlp.
- Only save videos you have permission to use.

## Signing
Builds use a temporary debug key. Uninstall the old app before installing a
new build.
