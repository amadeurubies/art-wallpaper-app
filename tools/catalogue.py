#!/usr/bin/env python3
"""Checks and extends Resources/catalogue.json. Needs only the Python that comes with Apple's Command Line Tools.

  python3 tools/catalogue.py licences        Ask Wikimedia Commons and each museum whether every image is still free to use.
  python3 tools/catalogue.py images [ID...]  Check that full-size images still download (about seven minutes for all of them).
  python3 tools/catalogue.py prepare         For works without a thumbnail: download the image, make the thumbnail and
                                             fill in "aspect" and "focus". A "focus" set by hand is kept.

Exits with an error if anything is wrong. The rules on dates are in Tests/WallpaperCoreTests/CatalogueTests.swift.
"""
import csv, http.client, io, json, re, subprocess, sys, tempfile, time, urllib.error, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FILE, THUMBS = ROOT / "Resources/catalogue.json", ROOT / "Resources/Thumbs"
AGENT = "ArtWallpaper-catalogue/1.0 (+https://github.com/amadeurubies/art-wallpaper-app)"
FREE = {"Public domain", "CC0"}
WIKIMEDIA = ("upload.wikimedia.org", "thumb.wikimedia.org")
NGA_LIST = "https://raw.githubusercontent.com/NationalGalleryOfArt/opendata/main/data/published_images.csv"


def get(url, tries=4):
    for n in range(tries):
        try:
            return urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": AGENT}), timeout=60)
        except urllib.error.HTTPError as e:
            if e.code not in (429, 500, 502, 503) or n == tries - 1: raise
            time.sleep(int(e.headers.get("Retry-After") or 0) or 10 * (n + 1))
        except (urllib.error.URLError, TimeoutError):
            if n == tries - 1: raise
            time.sleep(5)


def get_json(url): return json.load(get(url))
def host(work): return urllib.parse.urlparse(work["image"]).netloc
def file_name(work): return urllib.parse.unquote(work["source"].split("/File:", 1)[1]).replace("_", " ")


# Licences. Each checker takes the works from one source and returns {id: problem}.

def commons(works):
    """Compares the licence and the file address with what Commons says today."""
    bad = {}
    for i in range(0, len(works), 50):
        batch = {file_name(w): w for w in works[i:i + 50]}
        query = urllib.parse.urlencode({"action": "query", "format": "json", "formatversion": 2, "prop": "imageinfo", "iiprop": "url|extmetadata",
                                        "iiextmetadatafilter": "LicenseShortName", "titles": "|".join("File:" + n for n in batch)})
        answer = get_json("https://commons.wikimedia.org/w/api.php?" + query)["query"]
        renamed = {n["to"]: n["from"] for n in answer.get("normalized", [])}
        found = {renamed.get(p["title"], p["title"])[5:]: p for p in answer["pages"]}
        for name, w in batch.items():
            info = (found.get(name) or {}).get("imageinfo")
            if not info: bad[w["id"]] = "no longer on Commons"; continue
            licence = info[0]["extmetadata"].get("LicenseShortName", {}).get("value")
            stored = urllib.parse.unquote(urllib.parse.urlparse(info[0]["url"]).path.rsplit("/", 1)[1])   # drops Commons' tracking parameters
            if licence not in FREE: bad[w["id"]] = f"Commons now says “{licence}”"
            elif licence != w["licence"]: bad[w["id"]] = f"the catalogue says {w['licence']}, Commons says {licence}"
            elif stored not in urllib.parse.unquote(w["image"]).split("/"): bad[w["id"]] = "the image isn’t the file on its source page"
        time.sleep(1)
    return bad


def one_by_one(is_free):
    def check(works):
        def problem(w):
            try: return None if is_free(w) else "not marked as open access"
            except Exception as e: return f"couldn’t check: {e}"
        with ThreadPoolExecutor(3) as pool: return {w["id"]: p for w, p in zip(works, pool.map(problem, works)) if p}
    return check


def met(w):
    o = get_json("https://collectionapi.metmuseum.org/public/collection/v1/objects/" + w["source"].rstrip("/").split("/")[-1])
    return o["isPublicDomain"] and w["image"] in [o["primaryImage"], *o["additionalImages"]]


def cleveland(w):
    o = get_json("https://openaccess-api.clevelandart.org/api/artworks/" + w["source"].rstrip("/").split("/")[-1])["data"]
    return o["share_license_status"] == "CC0" and w["image"].split("/")[-1] in json.dumps(o["images"])


def yale(w):
    o = json.dumps(get_json("https://manifests.collections.yale.edu/v2/ycba/obj/" + w["source"].split(":")[-1]))
    return "Public Domain" in o and re.search(r"ycba:([0-9a-f-]{36})", w["image"])[1] in o


def nga(works):
    """The National Gallery of Art publishes one long list (90 MB) of its images, saying which are open access."""
    wanted = {re.search(r"[0-9a-f-]{36}", w["image"])[0]: w["id"] for w in works}
    number = {w["id"]: w["source"].rstrip("/").split("/")[-1] for w in works}
    bad = {i: "not in the gallery’s list of images" for i in wanted.values()}
    for row in csv.DictReader(io.TextIOWrapper(get(NGA_LIST), "utf-8")):
        i = wanted.get(row["uuid"])
        if i is None: continue
        if row["openaccess"] != "1": bad[i] = "not marked as open access"
        elif row["depictstmsobjectid"] != number[i]: bad[i] = "the image is of another work"
        else: del bad[i]
    return bad


CHECKS = {**dict.fromkeys(WIKIMEDIA, commons), "images.metmuseum.org": one_by_one(met), "openaccess-cdn.clevelandart.org": one_by_one(cleveland),
          "images.collections.yale.edu": one_by_one(yale), "api.nga.gov": nga}


def licences(works):
    groups, bad = {}, {}
    for w in works:
        if host(w) in CHECKS: groups.setdefault(CHECKS[host(w)], []).append(w)
        else: bad[w["id"]] = f"no licence check for {host(w)}; add one to tools/catalogue.py"
    with ThreadPoolExecutor(len(groups) or 1) as pool:
        for problems in pool.map(lambda g: g[0](g[1]), groups.items()): bad.update(problems)
    return bad


# Images

def images(works):
    """Asks for the first bytes of each image. One steady connection per site: Wikimedia turns away anything faster."""
    def site(group):
        name, members, bad, link = group[0], group[1], {}, None
        for n, w in enumerate(members):
            path = w["image"].split(name, 1)[1]
            for attempt in range(4):
                try:
                    link = link or http.client.HTTPSConnection(name, timeout=60)
                    link.request("GET", path, headers={"User-Agent": AGENT, "Range": "bytes=0-1023"})
                    r = link.getresponse(); start = r.read(1024); kind = r.getheader("Content-Type", "")
                    if r.status == 200: link.close(); link = None      # the site ignored Range, so don't read the rest
                    if r.status in (429, 503): time.sleep(int(r.getheader("Retry-After") or 0) or 20); continue
                    if r.status in (301, 302, 307, 308):               # the Met sends its images from a second server
                        follow = urllib.request.Request(r.getheader("Location"), headers={"User-Agent": AGENT, "Range": "bytes=0-1023"})
                        with urllib.request.urlopen(follow, timeout=60) as r: start = r.read(1024); kind = r.headers.get("Content-Type", "")
                    if r.status not in (200, 206) or not kind.startswith("image/") or not start: bad[w["id"]] = f"HTTP {r.status} {kind}"
                    else: bad.pop(w["id"], None)
                    break
                except (OSError, http.client.HTTPException) as e:   # URLError is an OSError
                    link = None; bad[w["id"]] = f"couldn’t connect: {e}"; time.sleep(3)
            else: bad.setdefault(w["id"], "refused four times")
            if n % 50 == 49: print(f"  {name}: {n + 1} of {len(members)}", flush=True)
            time.sleep(0.65)
        return bad
    groups = {}
    for w in works: groups.setdefault(host(w), []).append(w)
    with ThreadPoolExecutor(len(groups) or 1) as pool: return {i: p for bad in pool.map(site, groups.items()) for i, p in bad.items()}


# Preparing new works

def prepare(data):
    todo = [w for w in data["works"] if not (THUMBS / f"{w['id']}.jpg").exists() or "aspect" not in w]
    bad = {}
    with tempfile.TemporaryDirectory() as folder:
        jobs = []
        for w in todo:
            print("  downloading", w["id"], flush=True)
            try: (Path(folder) / w["id"]).write_bytes(get(w["image"]).read())
            except Exception as e: bad[w["id"]] = f"couldn’t download: {e}"; continue
            jobs.append(json.dumps({"id": w["id"], "file": f"{folder}/{w['id']}", "thumb": str(THUMBS / f"{w['id']}.jpg"), **({"trim": w["trim"]} if "trim" in w else {})}))
            time.sleep(0.7)
        if jobs:
            made = subprocess.run(["swift", str(ROOT / "tools/prepare.swift")], input="\n".join(jobs) + "\n", capture_output=True, text=True)
            results = {r["id"]: r for r in map(json.loads, made.stdout.splitlines())}
            for w in todo:
                if w["id"] in results: w["aspect"] = results[w["id"]]["aspect"]; w.setdefault("focus", results[w["id"]]["focus"])
                elif w["id"] not in bad: bad[w["id"]] = "couldn’t make a thumbnail: " + made.stderr[-300:]
    save(data)
    print(f"Prepared {len(todo) - len(bad)} works.")
    return bad


ORDER = ["id", "title", "originalTitle", "artist", "life", "date", "medium", "museum", "collections", "times", "aspect", "focus", "trim", "neverCrop", "image", "source", "licence"]


def save(data):
    """One work to a line, in order of id, with its fields in one order, so that changes are easy to read."""
    line = lambda x: json.dumps(x, ensure_ascii=False)
    works = [{k: w[k] for k in ORDER if k in w} for w in sorted(data["works"], key=lambda w: w["id"])]
    FILE.write_text('{\n"collections": [\n' + ",\n".join(map(line, data["collections"])) + '\n],\n"works": [\n' + ",\n".join(map(line, works)) + "\n]\n}\n", encoding="utf-8")


def main():
    command, ids = (sys.argv[1] if len(sys.argv) > 1 else ""), set(sys.argv[2:])
    data = json.loads(FILE.read_text(encoding="utf-8"))
    # Ids become file names, so check them before touching any file.
    unsafe = [w["id"] for w in data["works"] if not re.fullmatch(r"[a-z0-9-]+", w["id"])]
    if unsafe: sys.exit("Ids may hold only lowercase letters, digits and hyphens: " + ", ".join(map(repr, unsafe)))
    works = [w for w in data["works"] if not ids or w["id"] in ids]
    if command == "licences": bad = licences(works)
    elif command == "images": bad = images(works)
    elif command == "prepare": bad = prepare(data)
    else: sys.exit(__doc__)
    for i, problem in sorted(bad.items()): print(f"{i}: {problem}")
    if bad: sys.exit(f"{len(bad)} of {len(works)} works need attention.")
    print(f"All {len(works)} works are fine.")


if __name__ == "__main__": main()
