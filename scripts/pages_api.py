#!/usr/bin/env python3
"""Publish helper for hosts where api.github.com works but github.com:443 git
access is blocked (e.g. behind a filtered network).

Two subcommands, both stdlib-only:

  pages   <dir> <owner/repo> [branch]   publish a directory as a branch snapshot
                                        via the Git Data API (blobs -> tree ->
                                        commit -> ref), then ensure Pages is on.
  release <owner/repo> <tag> <notes> <file>...   create/update a Release and
                                        replace its assets (snapshot archive).

Token comes from $GITHUB_TOKEN.
"""
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.request

API = "https://api.github.com"
UPLOADS = "https://uploads.github.com"


def log(*a):
    print(*a, file=sys.stderr, flush=True)


def call(method, url, token=None, payload=None, ctype="application/json", timeout=120):
    data = None
    if payload is not None:
        data = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Accept", "application/vnd.github+json")
    if token:
        req.add_header("Authorization", "token " + token)
    if data is not None:
        req.add_header("Content-Type", ctype)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            body = r.read()
            return r.status, (json.loads(body) if body and body[:1] in b"{[" else body)
    except urllib.error.HTTPError as e:
        body = e.read()
        try:
            return e.code, json.loads(body)
        except Exception:
            return e.code, body


def must(step, status, body, ok=(200, 201, 204)):
    if status not in ok:
        raise SystemExit("%s failed: HTTP %s %s" % (step, status, str(body)[:400]))
    return body


def pages(directory, slug, branch):
    token = os.environ["GITHUB_TOKEN"]
    api = "%s/repos/%s" % (API, slug)

    # 1. blobs for every file
    entries = []
    total = 0
    for root, _, names in os.walk(directory):
        for n in sorted(names):
            path = os.path.join(root, n)
            rel = os.path.relpath(path, directory).replace(os.sep, "/")
            with open(path, "rb") as f:
                content = base64.b64encode(f.read()).decode()
            st, body = call("POST", api + "/git/blobs", token,
                            {"content": content, "encoding": "base64"})
            must("blob " + rel, st, body)
            entries.append({"path": rel, "mode": "100644", "type": "blob", "sha": body["sha"]})
            total += 1
            log("  blob %-70s %s" % (rel, body["sha"][:10]))

    # 2. tree (no base_tree => exact snapshot, stale files disappear)
    st, body = call("POST", api + "/git/trees", token, {"tree": entries})
    tree = must("tree", st, body)["sha"]

    # 3. parent commit, if the branch already exists
    parents = []
    st, body = call("GET", "%s/git/ref/heads/%s" % (api, branch), token)
    if st == 200:
        parents = [body["object"]["sha"]]
    elif st != 404:
        must("get ref", st, body)

    st, body = call("POST", api + "/git/commits", token,
                    {"message": "publish repository snapshot", "tree": tree, "parents": parents})
    commit = must("commit", st, body)["sha"]

    # 4. move/create the branch
    if parents:
        st, body = call("PATCH", "%s/git/refs/heads/%s" % (api, branch), token,
                        {"sha": commit, "force": True})
    else:
        st, body = call("POST", api + "/git/refs", token,
                        {"ref": "refs/heads/" + branch, "sha": commit})
    must("update ref " + branch, st, body)
    log("branch %s -> %s (%d files)" % (branch, commit[:10], total))

    # 5. Pages on (idempotent)
    st, body = call("POST", api + "/pages", token,
                    {"source": {"branch": branch, "path": "/"}})
    if st in (201, 204):
        log("pages: enabled from %s" % branch)
    elif st == 409:
        log("pages: already enabled")
    else:
        log("pages: HTTP %s (enable manually: Settings -> Pages)" % st)
    return commit


def upload_asset(release_upload_url, name, data, token):
    """POST one asset as a raw application/octet-stream body to uploads.github.com.

    Verified on a filtered network: the api.github.com .../assets endpoint 404s
    and multipart is rejected ("Bad Size"), while a raw body is accepted (201).
    """
    req = urllib.request.Request("%s?name=%s" % (release_upload_url, name),
                                 data=data, method="POST")
    req.add_header("Authorization", "token " + token)
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("Content-Type", "application/octet-stream")
    try:
        with urllib.request.urlopen(req, timeout=900) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read())
        except Exception:
            return e.code, {}


def release(slug, tag, notes, files):
    token = os.environ["GITHUB_TOKEN"]
    api = "%s/repos/%s" % (API, slug)

    st, body = call("GET", "%s/releases/tags/%s" % (api, tag), token)
    if st == 404:
        st, body = call("POST", api + "/releases", token,
                        {"tag_name": tag, "name": tag, "body": notes})
        must("create release", st, body)
        log("release %s created" % tag)
    else:
        must("get release", st, body)
    rid = body["id"]
    present = {a["name"] for a in body.get("assets", [])}

    # Idempotent and delete-free: assets are uploaded once and never removed.
    # Repeated DELETE+re-upload of the same name makes GitHub answer 400
    # "Multipart form data required" for minutes (observed); changing an already
    # published version is therefore a version bump, not an in-place edit.
    for path in files:
        name = os.path.basename(path)
        if name in present:
            log("  skip %s (already published)" % name)
            continue
        with open(path, "rb") as f:
            data = f.read()
        # Bursts of asset uploads make GitHub answer 400 "Multipart form data
        # required" for a while (secondary rate limit, observed); pace the loop
        # and back off generously.
        st, body = 0, {}
        for attempt in range(5):
            st, body = upload_asset("%s/releases/%d/assets" % (UPLOADS, rid), name, data, token)
            if st in (200, 201):
                break
            log("  %s: HTTP %s, retry %d" % (name, st, attempt + 1))
            time.sleep(30 * (attempt + 1))
        must("upload " + name, st, body, ok=(200, 201))
        log("  asset %-62s %d B" % (name, len(data)))
        time.sleep(2)
    return rid


def main(argv):
    if len(argv) < 3:
        raise SystemExit(__doc__)
    if not os.environ.get("GITHUB_TOKEN"):
        raise SystemExit("GITHUB_TOKEN is not set")
    cmd = argv[1]
    if cmd == "pages":
        pages(argv[2], argv[3], argv[4] if len(argv) > 4 else "gh-pages")
    elif cmd == "release":
        release(argv[2], argv[3], argv[4], argv[5:])
    else:
        raise SystemExit("unknown subcommand: " + cmd)


if __name__ == "__main__":
    main(sys.argv)
