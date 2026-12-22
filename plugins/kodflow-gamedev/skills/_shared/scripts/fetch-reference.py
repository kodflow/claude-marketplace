#!/usr/bin/env python3
"""Download one reference image with its licence, or refuse it.

    python3 -I fetch-reference.py --root DIR --url https://upload.wikimedia.org/…/File.jpg \
        --page https://commons.wikimedia.org/wiki/File:… --move diagonal-cut
    python3 -I fetch-reference.py --root DIR --url https://… --page https://… \
        --licence-id CC0-1.0 --author "…" --move diagonal-cut
    python3 -I fetch-reference.py --root DIR --url … --private …   (study copy, never committed)
    python3 -I fetch-reference.py --root DIR --confirm <sha256> --excerpt "<sentence of the page>"
    python3 -I fetch-reference.py --root DIR --keep <sha256> --move run-guard

https only, after every redirect; the body is cut at 5 MB; status 200; the
first bytes must be an image's (PNG, JPEG, GIF, WebP). The file is named by
its sha256. On Wikimedia Commons the licence and the author are read from the
API (imageinfo, extmetadata) and a file missing either is refused. On any
other host the caller states a licence id from the allow list below, and the
manifest records licence_verified: false — a person must confirm it.

Committable images go to art/reference/ (with a .gdignore, so Godot does not
import them) and art/reference/manifest.json, sorted, with no timestamp so
two fetches of the same set give the same bytes. --private, or a licence
outside the allow list, goes to .cache/anim-ref/ instead, which the project
ignores: a non-commercial image may be studied, never shipped.

--confirm is the second step for an image fetched with licence_verified false:
once the owner has read the licence on the description page, the script reads
that page again, checks that the sentence the owner quotes is on it, and only
then sets licence_verified to true and keeps the sentence in the entry.

An entry lists every move it serves in `moves` (an older one names a single
`move`, still read). Fetching an image again, or --keep, which downloads
nothing, adds a move; the owner's confirmation stays as long as the page and
the licence are the same.

Standard library only, Python 3.9 or later.
"""
import argparse
import codecs
import hashlib
import html
import json
import os
import pathlib
import re
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request

LIMIT = 5 * 1024 * 1024
TIMEOUT = 20
UA = "kodflow-gamedev-fetch-reference/1 (https://github.com/kodflow/claude-marketplace)"
COMMIT_DIR = pathlib.Path("art/reference")
PRIVATE_DIR = pathlib.Path(".cache/anim-ref")
COMMONS_API = "https://commons.wikimedia.org/w/api.php"
# Licences a commercial game may ship with attribution or without. NC and ND
# are absent on purpose; "unknown" is absent on purpose.
ALLOWED = {
    "CC0-1.0": "CC0 1.0", "PDM-1.0": "Public Domain Mark 1.0", "PD": "public domain",
    "CC-BY-4.0": "CC BY 4.0", "CC-BY-3.0": "CC BY 3.0", "CC-BY-2.0": "CC BY 2.0",
    "CC-BY-SA-4.0": "CC BY-SA 4.0", "CC-BY-SA-3.0": "CC BY-SA 3.0", "CC-BY-SA-2.0": "CC BY-SA 2.0",
}
COMMONS_SHORT = {
    "cc0": "CC0-1.0", "public domain": "PD", "pdm": "PDM-1.0",
    "cc by 4.0": "CC-BY-4.0", "cc by 3.0": "CC-BY-3.0", "cc by 2.0": "CC-BY-2.0",
    "cc by-sa 4.0": "CC-BY-SA-4.0", "cc by-sa 3.0": "CC-BY-SA-3.0", "cc by-sa 2.0": "CC-BY-SA-2.0",
}
MAGIC = ((b"\x89PNG\r\n\x1a\n", "png"), (b"\xff\xd8\xff", "jpg"), (b"GIF87a", "gif"), (b"GIF89a", "gif"))


class Refused(Exception):
    pass


class Body(bytes):
    """The bytes of a response, with the charset its Content-Type declares."""
    charset = None


def page_text(body):
    """A page decoded with the response's charset, else its own <meta>, else UTF-8."""
    meta = re.search(rb"(?i)<meta[^>]+?charset\s*=\s*[\"']?\s*([A-Za-z0-9._:-]+)", body[:4096])
    for label in (getattr(body, "charset", None), meta and meta.group(1).decode("ascii")):
        if not label:
            continue
        try:
            name = codecs.lookup(label).name
            # browsers read these two labels as windows-1252
            return body.decode("cp1252" if name in ("iso8859-1", "ascii") else name, "replace")
        except (LookupError, ValueError):
            pass
    return body.decode("utf-8", "replace")


class HttpsOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not newurl.lower().startswith("https://"):
            raise Refused(f"redirect to a non-https URL: {newurl}")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def kind_of(head):
    for sig, ext in MAGIC:
        if head.startswith(sig):
            return ext
    if head[:4] == b"RIFF" and head[8:12] == b"WEBP":
        return "webp"
    return None


def get(url, limit=LIMIT):
    if not url.lower().startswith("https://"):
        raise Refused(f"not https: {url}")
    opener = urllib.request.build_opener(HttpsOnly())
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    try:
        with opener.open(req, timeout=TIMEOUT) as r:
            if r.status != 200:
                raise Refused(f"status {r.status}")
            body = Body(r.read(limit + 1))
            body.charset = r.headers.get_content_charset()
            final = r.geturl()
    except urllib.error.HTTPError as e:
        raise Refused(f"status {e.code}")
    except (urllib.error.URLError, OSError) as e:
        raise Refused(f"fetch failed: {e}")
    if len(body) > limit:
        raise Refused(f"larger than {limit} bytes")
    if not final.lower().startswith("https://"):
        raise Refused(f"final URL is not https: {final}")
    return body, final


def file_title(u):
    """The Commons file a URL names — a file page, Special:FilePath, an upload or a
    thumbnail URL — as "File:<name>" with spaces for underscores, or None."""
    p = urllib.parse.urlparse(u or "")
    if p.netloc == "commons.wikimedia.org" and "/wiki/" in p.path:
        t = urllib.parse.unquote(p.path.split("/wiki/", 1)[1])
        if t.startswith("Special:FilePath/"):
            t = "File:" + t[len("Special:FilePath/"):]
        return t.replace("_", " ") if t.startswith("File:") else None
    if p.netloc in ("upload.wikimedia.org", "thumb.wikimedia.org"):
        parts = p.path.rstrip("/").split("/")
        name = parts[-2] if "/thumb/" in p.path else parts[-1]
        return "File:" + urllib.parse.unquote(name).replace("_", " ")
    return None


def commons_title(url, page):
    """The Commons file whose licence applies, or None when neither URL is Commons'."""
    return file_title(page) or file_title(url)


def same_file(title, url, final):
    """Commons metadata vouches only for the bytes of that very file: the URL asked
    for and the URL the bytes came from must both name it."""
    return file_title(url) == title and file_title(final) == title


def strip_tags(s):
    # Commons repeats some values in a hidden span ("Unknown author<span style=
    # "display: none;">Unknown author</span>"): the hidden copy is not text.
    s = re.sub(r"(?is)<(\w+)[^>]*display:\s*none[^>]*>.*?</\1>", " ", s or "")
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", s))).strip()


def commons_licence(meta):
    """(licence_id, author) from an extmetadata dict, or Refused."""
    short = strip_tags((meta.get("LicenseShortName") or {}).get("value", ""))
    author = strip_tags((meta.get("Artist") or {}).get("value", ""))
    if not short:
        raise Refused("Commons gives no licence for this file")
    if not author:
        raise Refused("Commons gives no author for this file")
    lid = COMMONS_SHORT.get(short.casefold())
    if lid is None and short.casefold().startswith("public domain"):
        lid = "PD"
    return lid or short, author


def commons_meta(title):
    q = urllib.parse.urlencode({"action": "query", "titles": title, "prop": "imageinfo",
                                "iiprop": "extmetadata|url", "format": "json", "formatversion": "2"})
    body, _ = get(f"{COMMONS_API}?{q}", limit=1024 * 1024)
    pages = (json.loads(body.decode("utf-8")).get("query") or {}).get("pages") or []
    if not pages or not pages[0].get("imageinfo"):
        raise Refused(f"Commons knows no file {title}")
    return pages[0]["imageinfo"][0].get("extmetadata") or {}


def atomic_write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".tmp-", dir=str(path.parent))
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        os.chmod(tmp, 0o644)
        os.replace(tmp, str(path))
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def read_manifest(path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def moves_of(rec):
    """The moves an entry serves; an older entry names one, in `move`."""
    return [m for m in rec.get("moves") or [rec.get("move")] if m]


def with_move(rec, move, old=None):
    """rec, serving `move` too, beside the moves `old` (default: rec) already served."""
    moves = set(moves_of(rec if old is None else old)) | ({move} if move else set())
    return dict({k: v for k, v in rec.items() if k != "move"}, moves=sorted(moves))


def find_entry(root, sha, private=False):
    """(manifest path, entry) of a fetched image, committable ones first, the
    study copy alone with `private`, or Refused."""
    for d in ((PRIVATE_DIR,) if private else (COMMIT_DIR, PRIVATE_DIR)):
        path = root / d / "manifest.json"
        for rec in read_manifest(path).get("images", []):
            if rec.get("sha256") == sha:
                return path, rec
    raise Refused(f"no {'study copy' if private else 'manifest entry'} has sha256 {sha}")


def add_to_manifest(path, rec):
    doc = read_manifest(path)
    items = [i for i in doc.get("images", []) if i.get("file") != rec["file"]] + [rec]
    items.sort(key=lambda i: i["file"])
    doc = dict(doc, schema="reference-manifest/v1", images=items)   # other keys (links) are kept
    atomic_write(path, (json.dumps(doc, indent=2, ensure_ascii=False, sort_keys=True) + "\n").encode())


def run(a, getter=get, meta_getter=commons_meta):
    root = pathlib.Path(a.root).resolve()
    title = commons_title(a.url, a.page)
    if title:
        lid, author = commons_licence(meta_getter(title))
        verified = True
    else:
        if not a.licence_id:
            raise Refused("not a Commons file: --licence-id is required, and a person must confirm it")
        lid, author, verified = a.licence_id, a.author or "", False
    private = a.private or lid not in ALLOWED
    body, final = getter(a.url)
    if title and not same_file(title.replace("_", " "), a.url, final):
        raise Refused(f"the licence read for {title} does not cover the bytes of {final}")
    ext = kind_of(body[:16])
    if not ext:
        raise Refused("the body is not a PNG, JPEG, GIF or WebP image")
    digest = hashlib.sha256(body).hexdigest()
    name = f"{digest}.{ext}"
    dest = root / (PRIVATE_DIR if private else COMMIT_DIR)
    atomic_write(dest / name, body)
    rec = {"file": name, "sha256": digest, "url": a.url, "final_url": final, "page": a.page or "",
           "licence_id": lid, "licence_verified": verified, "author": author, "committable": not private}
    old = next((i for i in read_manifest(dest / "manifest.json").get("images", []) if i.get("sha256") == digest), {})
    rec = with_move(rec, a.move, old)
    if (old.get("licence_verified") and not verified and rec["page"]
            and (old.get("page"), old.get("licence_id")) == (rec["page"], lid)):
        rec.update(licence_verified=True, author=author or old.get("author", ""))
        if "licence_excerpt" in old:
            rec["licence_excerpt"] = old["licence_excerpt"]
    if private:
        ign = dest / ".gitignore"
        if not ign.exists():
            atomic_write(ign, b"*\n")
        add_to_manifest(dest / "manifest.json", rec)
    else:
        gd = dest / ".gdignore"
        if not gd.exists():
            atomic_write(gd, b"")
        add_to_manifest(dest / "manifest.json", rec)
    return rec


def keep(a):
    """Give an image already on disk to one more move, without a download."""
    if not a.move:
        raise Refused("--keep needs --move, the move the image also serves")
    path, rec = find_entry(pathlib.Path(a.root).resolve(), a.keep, a.private)
    if not (path.parent / rec["file"]).is_file():
        raise Refused(f"{rec['file']} is listed but not on disk: fetch it again with --url")
    rec = with_move(rec, a.move)
    add_to_manifest(path, rec)
    return rec


def confirm(a, getter=get):
    """Mark a manifest entry licence_verified once its page shows the owner's sentence."""
    root = pathlib.Path(a.root).resolve()
    excerpt = re.sub(r"\s+", " ", html.unescape(a.excerpt or "")).strip()
    if len(excerpt) < 12:
        raise Refused("--excerpt must quote the licence sentence of the page (12 characters at least)")
    path, rec = find_entry(root, a.confirm, a.private)
    if rec.get("licence_verified"):
        return rec
    if not rec.get("page"):
        raise Refused("this entry has no description page to check the sentence on")
    body, _ = getter(rec["page"], limit=2 * 1024 * 1024)
    text = strip_tags(page_text(body))
    squeeze = lambda t: re.sub(r"\s+", "", t).casefold()      # a tag may split a sentence
    if squeeze(excerpt) not in squeeze(text):
        raise Refused(f"the sentence is not on {rec['page']}")
    rec = dict(rec, licence_verified=True, licence_excerpt=excerpt)
    add_to_manifest(path, rec)
    return rec


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--root", default=".")
    ap.add_argument("--url", help="the image's URL (not with --confirm or --keep)")
    ap.add_argument("--keep", metavar="SHA256", help="give a fetched image to one more --move, without a download")
    ap.add_argument("--confirm", metavar="SHA256", help="confirm the licence of a fetched image (needs --excerpt)")
    ap.add_argument("--excerpt", help="the licence sentence the owner read on the description page")
    ap.add_argument("--page", help="the page that describes the image (Commons file page, museum record)")
    ap.add_argument("--licence-id", help=f"one of {', '.join(sorted(ALLOWED))}, for a non-Commons host")
    ap.add_argument("--author")
    ap.add_argument("--move")
    ap.add_argument("--private", action="store_true", help="study copy under .cache/anim-ref/, never committed; with --keep or --confirm, that copy")
    a = ap.parse_args(argv)
    try:
        if a.confirm:
            rec = confirm(a)
        elif a.keep:
            rec = keep(a)
        elif a.url:
            rec = run(a)
        else:
            ap.error("--url is required without --confirm or --keep")
    except Refused as e:
        print(f"fetch-reference: refused: {e}", file=sys.stderr)
        return 1
    print(json.dumps(rec, indent=2, ensure_ascii=False, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
