"""K-Downloader server: link resolver and admin control. (c) YEOM BROS"""
import base64, hmac, html, json, os, pathlib, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

import yt_dlp

PLATFORMS = {
    "instagram": ("Instagram", ["instagram.com"]),
    "pinterest": ("Pinterest", ["pinterest.com", "pin.it"]),
    "douyin": ("Douyin", ["douyin.com", "iesdouyin.com"]),
    "kuaishou": ("Kuaishou", ["kuaishou.com", "chenzhongtech.com"]),
    "kuaikaw": ("Kuaikaw", ["kuaikaw.cn"]),
    "wetv": ("WeTV", ["wetv.vip"]),
    "tiktok": ("TikTok", ["tiktok.com"]),
}
CONFIG = pathlib.Path(os.environ.get("CONFIG_FILE", "config.json"))
PASSWORD = os.environ.get("ADMIN_PASSWORD", "")
COOKIES = os.environ.get("COOKIES_FILE", "")  # optional, for logged-in content
MAX_ITEMS = int(os.environ.get("MAX_ITEMS", "100"))


def load_config():
    config = {"maintenance": False, "message": "", "platforms": {k: True for k in PLATFORMS}}
    try:
        saved = json.loads(CONFIG.read_text())
        config["platforms"].update(saved.pop("platforms", {}))
        config.update(saved)
    except (OSError, ValueError):
        pass
    return config


def platform_of(url):
    parts = urlsplit(url)
    host = (parts.hostname or "").lower()
    if parts.scheme not in ("http", "https"):
        return None
    for key, (_, domains) in PLATFORMS.items():
        if any(host == d or host.endswith("." + d) for d in domains):
            return key
    return None


def is_watermarked(f):
    text = " ".join(str(f.get(k) or "") for k in ("format_id", "format_note", "format")).lower()
    clean = ("no watermark", "no_watermark", "nowatermark", "without", "unwatermark", "non-watermark")
    return "watermark" in text and not any(w in text for w in clean)


def options_from(info):
    """Single-file, watermark-free videos (picture and sound together), best first.
    Returns (options, number of watermarked copies that were skipped)."""
    found, skipped = {}, 0
    for f in info.get("formats") or [info]:
        url = (f.get("url") or "").replace("/playwm/", "/play/")  # Douyin: the clean copy
        if not url.startswith("http") or f.get("protocol", "https") not in ("http", "https"):
            continue
        if f.get("vcodec") == "none" or f.get("acodec") == "none":
            continue
        if f.get("ext") not in ("mp4", "mov", "webm"):
            continue
        if is_watermarked(f):
            skipped += 1
            continue
        height = f.get("height") or 0
        headers = {k: v for k, v in (f.get("http_headers") or {}).items()
                   if k.lower() in ("user-agent", "referer", "accept")}
        found[height] = {"label": f"{height}p" if height else "Video", "url": url, "headers": headers}
    return [found[h] for h in sorted(found, reverse=True)], skipped


def list_entries(info, config):
    """The posts of a profile or playlist, limited to turned-on platforms."""
    items = []
    for e in info.get("entries") or []:
        if not isinstance(e, dict):
            continue
        url = e.get("webpage_url") or e.get("url") or ""
        key = platform_of(url)
        if not key or not config["platforms"].get(key, True):
            continue
        thumbs = e.get("thumbnails") or []
        thumb = e.get("thumbnail") or (thumbs[-1].get("url") if thumbs and isinstance(thumbs[-1], dict) else "")
        items.append({"title": e.get("title") or e.get("id") or "Video", "url": url, "thumbnail": thumb or ""})
        if len(items) >= MAX_ITEMS:
            break
    return items


def friendly(error):
    text = str(error).lower()
    if "drm" in text:
        return "This video is copy-protected (DRM) and cannot be downloaded."
    if any(w in text for w in ("login", "log in", "cookies", "sign in", "private")):
        return "This needs a login or is private. The server owner can add cookies (see README)."
    return "Could not read this link. It may be private, paid, or unsupported."


class Handler(BaseHTTPRequestHandler):
    def reply(self, status, body, kind="application/json", extra=None):
        data = (body if isinstance(body, str) else json.dumps(body)).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind + "; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        for name, value in (extra or {}).items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def is_admin(self):
        expected = "Basic " + base64.b64encode(f"admin:{PASSWORD}".encode()).decode()
        given = self.headers.get("Authorization", "")
        if PASSWORD and hmac.compare_digest(given.encode(), expected.encode()):
            return True
        if given:
            time.sleep(2)  # slows password guessing
        self.reply(401, {"error": "Login required"},
                   extra={"WWW-Authenticate": 'Basic realm="K-Downloader admin"'})
        return False

    def do_GET(self):
        parts = urlsplit(self.path)
        if parts.path == "/config":
            return self.reply(200, load_config())
        if parts.path == "/resolve":
            return self.resolve(parse_qs(parts.query).get("url", [""])[0])
        if parts.path == "/admin":
            if self.is_admin():
                self.admin_page()
            return
        self.reply(404, {"error": "Not found"})

    def resolve(self, url):
        config = load_config()
        if config["maintenance"]:
            return self.reply(503, {"error": config["message"] or "Under maintenance."})
        key = platform_of(url)
        if not key:
            return self.reply(400, {"error": "This site is not supported."})
        if not config["platforms"][key]:
            return self.reply(403, {"error": f"{PLATFORMS[key][0]} is turned off."})
        settings = {"quiet": True, "socket_timeout": 20,
                    "extract_flat": "in_playlist", "playlistend": MAX_ITEMS}
        if COOKIES:
            settings["cookiefile"] = COOKIES
        try:
            with yt_dlp.YoutubeDL(settings) as ydl:
                info = ydl.extract_info(url, download=False)
        except Exception as error:
            print("resolve failed:", error)
            return self.reply(502, {"error": friendly(error)})
        title = info.get("title") or "Video"
        if info.get("_type") == "playlist":  # a profile, stories or a collection
            items = list_entries(info, config)
            if not items:
                return self.reply(404, {"error": "No videos found here. It may be private or empty."})
            return self.reply(200, {"kind": "profile", "title": title, "items": items})
        options, skipped = options_from(info)
        if not options:
            message = ("Only a watermarked copy was found, so it was not offered."
                       if skipped else "No downloadable video in this post.")
            return self.reply(404, {"error": message})
        self.reply(200, {"kind": "video", "title": title, "options": options})

    def admin_page(self):
        config = load_config()

        def box(name, label, on):
            return f'<p><label><input type="checkbox" name="{name}" {"checked" if on else ""}> {label}</label></p>'

        page = ('<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">'
                '<title>K-Downloader Admin</title><body style="font-family:sans-serif;max-width:420px;margin:24px auto;padding:0 16px">'
                '<h1>K-Downloader Admin</h1><form method="post" action="/admin">'
                + box("maintenance", "Maintenance mode (blocks all downloads)", config["maintenance"])
                + '<p>Message shown in the app<br><input name="message" maxlength="200" style="width:100%" value="'
                + html.escape(config["message"]) + '"></p><h2>Platforms</h2>'
                + "".join(box(k, v[0], config["platforms"][k]) for k, v in PLATFORMS.items())
                + '<button>Save</button></form><p>&copy; 2026 YEOM BROS</p>')
        self.reply(200, page, "text/html")

    def do_POST(self):
        if self.path != "/admin":
            return self.reply(404, {"error": "Not found"})
        if not self.is_admin():
            return
        origin = self.headers.get("Origin")
        if origin and urlsplit(origin).netloc != self.headers.get("Host"):
            return self.reply(403, {"error": "Wrong origin"})
        length = min(int(self.headers.get("Content-Length", 0)), 4096)
        form = parse_qs(self.rfile.read(length).decode())
        CONFIG.write_text(json.dumps({
            "maintenance": "maintenance" in form,
            "message": form.get("message", [""])[0][:200],
            "platforms": {k: k in form for k in PLATFORMS},
        }))
        self.reply(303, {}, extra={"Location": "/admin"})


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", 8000))), Handler).serve_forever()
