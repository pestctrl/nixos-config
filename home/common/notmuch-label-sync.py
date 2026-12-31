"""Push notmuch tags to Fastmail as labels (folder copies).

Run from the notmuch pre-new hook, after afew's MailMover, so the database
already reflects its moves; the `notmuch new` that follows indexes our
copies. The labels, folders and notmuch binary come from a JSON config
written by notmuch.nix (see `labelSync` there for the rules).

  -n       dry run: print what would change
  --force  allow more than MAX_MESSAGES changes (otherwise refuse and exit
           1, which fails the sync and keeps your tags intact)
"""
import json
import os
import shutil
import socket
import subprocess
import sys
import time

CONFIG_PATH = os.environ.get("NOTMUCH_LABEL_SYNC_CONFIG", "@config@")
with open(CONFIG_PATH) as fh:
    CONFIG = json.load(fh)
NOTMUCH = CONFIG["notmuch"]
LABELS = CONFIG["labels"]
ARCHIVE = CONFIG["archive"]
MAX_MESSAGES = 100
DRY = "-n" in sys.argv[1:]
FORCE = "--force" in sys.argv[1:]
SEQ = [0]


def nm(*args):
    return subprocess.run([NOTMUCH, *args], check=True,
                          capture_output=True, text=True).stdout


def fq(folders):
    return "(" + " OR ".join('folder:"%s"' % f for f in folders) + ")"


def idq(mid):
    return 'id:"%s"' % mid.replace('"', '""')


ROOT = nm("config", "get", "database.mail_root").strip()


def folder_of(path):
    return os.path.relpath(os.path.dirname(os.path.dirname(path)), ROOT)


def candidates_query():
    parts = []
    for lab in LABELS:
        parts.append("(tag:%s AND NOT %s)" % (lab["tag"], fq(lab["family"])))
        parts.append("(NOT tag:%s AND %s)" % (lab["tag"], fq(lab["family"])))
        if lab["unarchive"]:
            # left over from an un-archive whose delete was deferred
            parts.append('(tag:%s AND %s AND folder:"%s")'
                         % (lab["tag"], fq(lab["family"]), ARCHIVE))
    return "NOT tag:deleted AND (" + " OR ".join(parts) + ")"


def plan(mid):
    tags = set(nm("search", "--exclude=false", "--output=tags", idq(mid)).split())
    files = [f for f in nm("search", "--exclude=false", "--output=files",
                           idq(mid)).splitlines() if os.path.exists(f)]
    if not files:
        return None
    have = {folder_of(f) for f in files}
    want = set(have)
    for lab in LABELS:
        family = set(lab["family"])
        if lab["tag"] in tags:
            if not have & family:
                want.add(lab["folder"])
            elif lab["unarchive"]:
                want.discard(ARCHIVE)
        else:
            want -= family
            if lab["archiveOnRemove"] and have & family:
                want.add(ARCHIVE)
    if not want:
        want.add(ARCHIVE)
    add = sorted(want - have)
    drop = [f for f in files if folder_of(f) not in want]
    # Only delete once a copy we keep is on the server (offlineimap
    # adds U=<uid> on upload), so the email is never left without a
    # mailbox there, whatever order offlineimap syncs folders in.
    # Deferred deletes happen on a later run.
    kept = [f for f in files if f not in drop]
    if not any(",U=" in os.path.basename(f) for f in kept):
        drop = []
    if not add and not drop:
        return None
    return files, add, drop


def new_path(src, folder):
    SEQ[0] += 1
    base = os.path.basename(src)
    flags = base.rsplit(":2,", 1)[1] if ":2," in base else ""
    cur = os.path.join(ROOT, folder, "cur")
    if not os.path.isdir(cur):
        raise SystemExit("notmuch-label-sync: no maildir %s" % cur)
    name = "%d_%d_%d.%s:2,%s" % (time.time(), os.getpid(), SEQ[0],
                                 socket.gethostname(), flags)
    return os.path.join(cur, name)


def main():
    # pre-new runs before notmuch rescans, so filenames offlineimap has
    # just renamed (adding U=<uid> after an upload) are stale in the
    # database; without this, the second run of a sync re-copies them.
    nm("new", "--no-hooks", "--quiet")
    mids = json.loads(nm("search", "--exclude=false", "--format=json",
                         "--output=messages", candidates_query()))
    plans = [(m, p) for m in mids for p in [plan(m)] if p]
    for m, (files, add, drop) in plans:
        print("notmuch-label-sync: %s +[%s] -[%s]" % (
            m, " ".join(add), " ".join(folder_of(f) for f in drop)))
    if DRY or not plans:
        return 0
    if len(plans) > MAX_MESSAGES and not FORCE:
        print("notmuch-label-sync: %d messages would change (limit %d); "
              "check with -n, then run with --force" % (len(plans), MAX_MESSAGES),
              file=sys.stderr)
        return 1
    for m, (files, add, drop) in plans:
        for folder in add:
            shutil.copy2(files[0], new_path(files[0], folder))
        for f in drop:
            os.remove(f)
    return 0


sys.exit(main())
