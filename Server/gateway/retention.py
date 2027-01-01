from pathlib import Path
from hashlib import sha256
root=Path('/opt/hermes')
# Appended to the reviewed connector patch when assembling the private gateway image.
# Settled native inputs have their own owner-aware release API. A second, unrelated
# sweep prunes flat cache files (e.g. Mac screenshots) without consulting chat history.
def _retention_patch(name, digest, edits):
    source = root / name
    if sha256(source.read_bytes()).hexdigest() != digest:
        raise RuntimeError('Review updated media housekeeping: ' + name)
    text = source.read_text()
    for old, new in edits:
        if text.count(old) != 1:
            raise RuntimeError('Unexpected housekeeping source: ' + name)
        text = text.replace(old, new)
    compile(text, name, 'exec')
    source.write_text(text)


_retention_patch('gateway/session_ingress_media.py',
    '0b6a879a40fb09f1f647a7bfa846ea6164f5542610c457753e2f35b9a4d379a7', [
        ('whatever the transcript says,', 'unless the transcript still names them,'),
        ('list(stale.values()), retain_history=False', 'list(stale.values()), retain_history=True')])

_prune = r'''
def _prune_unreferenced_media(directory, max_age):
    """Keep stored chat attachments. Treat unavailable history as unknown ownership."""
    import json
    import re
    import sqlite3
    import stat
    import time
    from contextlib import closing

    home = get_hermes_home().resolve()
    directory = Path(directory)
    if directory.resolve() != directory or not directory.is_relative_to(home):
        return 0
    db = home / 'state.db'
    if not db.is_file() or db.is_symlink():
        return 0
    cutoff = time.time() - max_age
    def kind_is_import(folder, path):
        return (folder == home / 'cache/images' and
                re.fullmatch(r'iolite-mac-[a-f0-9]{64}\.png', path.name))
    candidates = {}
    try:
        for path in directory.iterdir():
            info = path.lstat()
            # Explicitly imported Mac aliases are the only stored copy of legacy
            # attachments. Their messages refer to the original local path.
            if kind_is_import(directory, path):
                continue
            if stat.S_ISREG(info.st_mode) and info.st_mtime < cutoff:
                candidates[path] = (info.st_dev, info.st_ino, info.st_mtime_ns, info.st_size)
        if not candidates:
            return 0
        # One scan, limited to rows mentioning the directory. No access to a path supplied
        # by a message. Never follow symlinks or change the original file timestamps.
        prefix = str(directory) + '/'
        with closing(sqlite3.connect(db.as_uri() + '?mode=ro', uri=True, timeout=1)) as conn:
            cols = {row[1] for row in conn.execute("pragma table_info(messages)")}
            fields = [f for f in ('content', 'display_metadata', 'api_content') if f in cols]
            if 'content' not in fields:
                return 0
            sql = 'SELECT ' + ','.join(fields) + ' FROM messages WHERE ' + ' OR '.join(
                'instr(' + f + ',?)' for f in fields)
            by_path = {str(path): path for path in candidates}
            for row in conn.execute(sql, [prefix] * len(fields)):
                for value in row:
                    if not value:
                        continue
                    text = (value.decode('utf-8', 'replace') if isinstance(value, bytes) else str(value))
                    if prefix not in text:
                        continue
                    for raw in tuple(by_path):
                        if raw in text or json.dumps(raw)[1:-1] in text:
                            candidates.pop(by_path.pop(raw))
                if not candidates:
                    return 0
    except (OSError, sqlite3.Error):
        return 0
    count = 0
    for path, identity in candidates.items():
        try:
            info = path.lstat()
            if identity == (info.st_dev, info.st_ino, info.st_mtime_ns, info.st_size):
                path.unlink()
                count += 1
        except OSError:
            continue
    return count

'''
_retention_patch('gateway/platforms/base.py',
    '51bc2d1f26c7cc94c184a83c0551f1c5fa0e03da6dc2d33cf817d617ef642d8d', [
        ('def _cache_dir_accessors(', _prune + '\ndef _cache_dir_accessors('),
        ('return unlink_files_older_than(get_dir(), "*", max_age_hours * 3600)',
         'return _prune_unreferenced_media(get_dir(), max_age_hours * 3600)')])
