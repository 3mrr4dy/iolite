"""Add native device pairing to the same login service and cookie lifecycle."""
from pathlib import Path
from hashlib import sha256
base=Path('/opt/hermes/hermes_cli/dashboard_auth')
for name, digest in {
    "routes.py":"ce2f025f981b7cab223898492d527ce8854e6c90449d28498fcc6d27258395d2",
    "middleware.py":"b69f0ccb271edce0439baffed2c1e142e4f39c5ea1b14a202e53662e035071d3",
    "../../plugins/dashboard_auth/basic/__init__.py":"565ca99a3dfc20b928fdc55643c7c82a37ab0f23f70c99f197bdb8030dfbaf4b"}.items():
    if sha256((base/name).read_bytes()).hexdigest()!=digest:raise RuntimeError("Review changes to the sign-in service")
routes=base/"routes.py"
middleware=base/"middleware.py"
needle='"/auth/native/refresh", "/auth/native/logout",'
s=middleware.read_text()
assert s.count(needle)==1
middleware.write_text(s.replace(needle,needle+' "/auth/iolite/pair",'))
routes.write_text(routes.read_text()+"""
from . import pairings as _phone_pairings
import sys as _phone_runtime
_phone_pairings.register(_phone_runtime.modules[__name__])
""")
for p in [routes,middleware,base/"pairings.py"]:compile(p.read_text(),str(p),"exec")
