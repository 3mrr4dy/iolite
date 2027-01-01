"""Keep the high-frequency Mac controls direct within their existing toolset."""
from hashlib import sha256
from pathlib import Path
p=Path('/opt/hermes/tools/deferral.py')
if sha256(p.read_bytes()).hexdigest() != 'e14c11438fc4588e9b0eee9ced40397fc65f46818b27bddc074ace4a30b878d7':
    raise RuntimeError('Review upstream tool classification for this image')
s=p.read_text()
i=s.index('    return toolset is not None and (',s.index('def is_deferrable_tool_name('))
# This classifies only already enabled definitions. Existing explicit deferrals take priority.
s=s[:i]+'''    # Retain the operation schema on the wire for multi-step window input.
    # Tool availability, execution, approval and other plugin tools are unchanged.
    if toolset == "mac_tasks" and name in {"mac_window", "mac_app", "mac_read"}:
        return False
'''+s[i:]
compile(s,str(p),'exec')
p.write_text(s)
print('patched',sha256(p.read_bytes()).hexdigest())
