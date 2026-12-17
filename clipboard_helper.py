#!/usr/bin/env python3
"""Local pin storage and clipboard operations. No daemon or network."""
import base64
import json
import io
import os
from pathlib import Path
import re
import selectors
import sqlite3
import subprocess as sp
import sys
import time
import uuid

os.umask(0o077)
STATE = Path(os.environ.get('XDG_STATE_HOME') or Path.home()/'.local/state')/'caelestia-clipboard'
MAX_PIN = 64*1024*1024
MAX_PREVIEW = 8*1024*1024
MAX_IMAGE_PIXELS = 32_000_000
MAX_SEARCH_BYTES = 2*1024*1024
SEARCH_SECONDS = 8
PREVIEW_SIZES = {"thumb": (192, 120), "large": (600, 420)}

def run(args, data=None, timeout=15):
    return sp.run(args, input=data, stdout=sp.PIPE, stderr=sp.PIPE, check=True, timeout=timeout).stdout

def db():
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    conn = sqlite3.connect(STATE/'pins.sqlite3', timeout=5)
    conn.execute('CREATE TABLE IF NOT EXISTS pins (uid TEXT PRIMARY KEY, source_uid TEXT, preview TEXT NOT NULL, mime TEXT NOT NULL, payload BLOB NOT NULL, created INTEGER NOT NULL)')
    return conn

def active():
    try:
        obj = json.loads(run(['hyprctl','-j','activewindow']))
        return {'address': obj.get('address',''), 'class': obj.get('class','')}
    except (ValueError, OSError, sp.SubprocessError):
        return {'address':'','class':''}

def row(uid, preview, mime=None, pinned=False):
    if mime is None:
        m = re.search(r'^\[\[ binary data .*\b(png|jpe?g|gif|webp|bmp|tiff)\b',preview,re.I)
        mime = m.group(1).lower() if m else ''
        if mime == 'jpg': mime = 'jpeg'
    return dict(uid=uid, preview=preview, image=bool(mime), mime=mime, pinned=pinned, sourceUid="")

def history(timeout=15):
    rows=[]
    for line in run(['cliphist','list'], timeout=timeout).decode('utf-8','replace').splitlines():
        uid, sep, preview = line.partition('\t')
        if sep and uid.isdecimal(): rows.append(row(uid,preview))
    return rows

def raw(uid, limit=None, timeout=15):
    if uid.startswith('p-'):
        with db() as c:
            record=c.execute('SELECT '+('substr(payload,1,?)' if limit else 'payload')+' FROM pins WHERE uid=?', (limit+1,uid) if limit else (uid,)).fetchone()
        if record is None: raise ValueError('pin missing')
        return record[0]
    if not uid.isdecimal(): raise ValueError('invalid id')
    if limit is None: return run(['cliphist','decode',uid], timeout=timeout)
    # A blocking read() can outlive a subprocess timeout. Read only when
    # the pipe is ready and enforce one deadline for both read and wait.
    deadline = time.monotonic() + timeout
    with sp.Popen(['cliphist','decode',uid], stdout=sp.PIPE, stderr=sp.DEVNULL) as p:
        data = bytearray()
        try:
            with selectors.DefaultSelector() as selector:
                selector.register(p.stdout, selectors.EVENT_READ)
                while len(data) <= limit:
                    left = deadline - time.monotonic()
                    if left <= 0 or not selector.select(left):
                        raise sp.TimeoutExpired(p.args, timeout)
                    chunk = os.read(p.stdout.fileno(), min(65536, limit+1-len(data)))
                    if not chunk:
                        break
                    data.extend(chunk)
                if len(data) > limit:
                    return bytes(data)
            if p.wait(timeout=max(0, deadline-time.monotonic())):
                raise ValueError('decode failed')
            return bytes(data)
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()

def search_matches(query, rows, deadline):
    """Return matching IDs, not payloads. Bound memory and work per search."""
    needle = query.casefold()
    ids = []
    complete = True
    for entry in rows:
        if needle in entry['preview'].casefold():
            ids.append(entry['uid'])
            continue
        if entry['image']:
            continue
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            complete = False
            break
        try:
            data = raw(entry['uid'], MAX_SEARCH_BYTES, timeout=min(remaining, 1.0))
            if len(data) > MAX_SEARCH_BYTES:
                complete = False
            if needle in data[:MAX_SEARCH_BYTES].decode('utf-8', 'replace').casefold():
                ids.append(entry['uid'])
        except (ValueError, OSError, sqlite3.Error, sp.SubprocessError):
            complete = False
    return {'ids': ids, 'complete': complete}

def list_entries(timeout=15):
    with db() as c:
        pins = c.execute('SELECT uid,source_uid,preview,mime FROM pins ORDER BY created DESC').fetchall()
    hidden = {(source,preview) for _,source,preview,_ in pins if source}
    rows = [dict(row(uid,preview,mime,True), sourceUid=source or "") for uid,source,preview,mime in pins]
    rows.extend(r for r in history(timeout=timeout) if (r['uid'],r['preview']) not in hidden)
    return rows

def resized_preview(uid, size):
    # Only the worker sees the original; QML receives a small PNG. No disk cache.
    from PIL import Image, UnidentifiedImageError
    import warnings
    try:
        os.nice(5)
    except OSError:
        pass
    data = raw(uid, MAX_PREVIEW)
    if not data or len(data) > MAX_PREVIEW:
        return
    Image.MAX_IMAGE_PIXELS = MAX_IMAGE_PIXELS
    try:
        with warnings.catch_warnings():
            warnings.simplefilter('error', Image.DecompressionBombWarning)
            with Image.open(io.BytesIO(data)) as im:
                if im.width * im.height > MAX_IMAGE_PIXELS:
                    return
                im.thumbnail(size, Image.Resampling.BICUBIC, reducing_gap=2.0)
                # Preserve transparent pixels; normalize unusual formats only after scaling.
                mode = 'RGBA' if ('A' in im.getbands() or 'transparency' in im.info) else 'RGB'
                small = im.convert(mode)
                out = io.BytesIO()
                small.save(out, format='PNG', compress_level=1)
                print(base64.b64encode(out.getvalue()).decode('ascii'))
    except (UnidentifiedImageError, Image.DecompressionBombError,
            Image.DecompressionBombWarning, OSError, ValueError):
        # Unsupported or oversized images keep the existing placeholder icon.
        return

def main(args):
    action,*a=args
    if action=='list':
        target=active()
        print(json.dumps({'entries':list_entries(),'target':target},ensure_ascii=False))
    elif action=='search':
        # Read one JSON line through stdin; private search terms are not argv.
        query = json.loads(sys.stdin.readline())
        if not isinstance(query, str) or not query or len(query) > 4096:
            raise ValueError('invalid search query')
        deadline = time.monotonic() + SEARCH_SECONDS
        rows = list_entries(timeout=min(SEARCH_SECONDS, 3))
        print(json.dumps(search_matches(query, rows, deadline)))
    elif action=='pin':
        uid=a[0]
        entry=next((r for r in history() if r['uid']==uid),None)
        if not entry: raise ValueError('entry missing')
        data=raw(uid,MAX_PIN)
        if not data or len(data)>MAX_PIN: raise ValueError('entry exceeds 64 MiB or is empty')
        with db() as c:
            if c.execute('SELECT 1 FROM pins WHERE payload=? AND mime=? LIMIT 1',(data,entry['mime'])).fetchone():
                raise ValueError('entry is already pinned')
            if c.execute('SELECT COALESCE(SUM(length(payload)),0) FROM pins').fetchone()[0]+len(data)>256*1024*1024: raise ValueError('pin storage limit')
            c.execute('INSERT INTO pins VALUES (?,?,?,?,?,?)',('p-'+uuid.uuid4().hex,uid,entry['preview'],entry['mime'],data,time.time_ns()))
    elif action=='unpin':
        uid=a[0]
        data=raw(uid)
        # Restore to regular history first, even if it had been wiped.
        run(['cliphist','store'],data)
        with db() as c: c.execute('DELETE FROM pins WHERE uid=?',(uid,))
    elif action=='copy':
        uid,mime=a
        data=raw(uid)
        if not data: raise ValueError('empty entry')
        cmd=['wl-copy']+(['--type','image/'+mime] if mime else [])
        sp.run(cmd,input=data,stdout=sp.DEVNULL,stderr=sp.DEVNULL,check=True,timeout=15)
    elif action=='preview':
        resized_preview(a[0], PREVIEW_SIZES[a[1] if len(a)>1 else 'thumb'])
    elif action=='wipe':
        run(['wl-copy','--clear'])
        run(['cliphist','wipe'])
        with db() as c: c.execute('UPDATE pins SET source_uid=NULL')
    elif action=='paste':
        address,window_class=a
        if not address or address=='0x0': return
        # Wait for the layer surface to disappear; never paste into a different window.
        time.sleep(0.18)
        if active()['address']!=address: return
        cls=window_class.lower()
        terminal=cls=='st' or any(x in cls for x in ('kitty','alacritty','foot','wezterm','konsole','ghostty','terminal','xterm'))
        cmd=['wtype','-M','ctrl']+(['-M','shift'] if terminal else [])+['-k','v']+(['-m','shift'] if terminal else [])+['-m','ctrl']
        sp.run(cmd,check=True,timeout=3)
    else: raise ValueError('unknown action')

if __name__=='__main__':
    try: main(sys.argv[1:])
    except (ValueError,OSError,sqlite3.Error,sp.SubprocessError) as e:
        print('Clipboard operation failed: '+str(e),file=sys.stderr)
        sys.exit(1)
