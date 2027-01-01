"""Keep each MCP server's saved sign-in to itself when servers are added, replaced or removed.

Hermes files a server's key and OAuth grant under a shortened form of its name, so two names can
share one credential, and a name used again can find the last one's. This changes the dashboard's
POST, PUT and DELETE /api/mcp/servers, and the installs approved on a chat's connection card. Only
DELETE removes credentials: a PUT may come from an old copy of the list, so one that leaves out a
server with saved credentials is refused. Nothing stored is touched by applying this.
"""
import sys
from hashlib import sha256
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('/opt/hermes')
# The patch relies on how these derive names and delete credentials, so each must be the reviewed one.
reviewed = {
    'hermes_cli/web_routers/mcp.py': '781bb9418f957ce7c92fe2c7f9c749b3334e8c9bf66b1d1fc85d310fbd0494a5',
    'hermes_cli/mcp_config.py': '95c96823eb89ca07b825c0bcfd7d406b3d7aae9716f3d94408ebb230ce61820d',
    'hermes_cli/config.py': 'f078ef880c99db5cbce12baed191a7e683a16940000d92204fc510213a859088',
    'tools/mcp/auth/storage.py': 'da72cb58bc9ce7840b67f27881d3c0317549a5627f5b9f606ba49fe81871ebdc',
    'tools/connectors/mcp_ops.py': 'da035fb5ac9c9f2e8e295f3a847fefa8005a75a4f8ac1ce436a15bceea91cd14',
    'tools/connectors/mcp_oauth.py': '7d94776b1ef8b45b85643e1ae171b1a44fdfd6467f8f4020a3c6ac3769fd8ce7',
}
for name, digest in reviewed.items():
    if sha256((root / name).read_bytes()).hexdigest() != digest:
        raise RuntimeError(f'Review updated base before changing connector scope: {name}')

target = 'hermes_cli/web_routers/mcp.py'
patched = {}


def replace(old, new):
    text = patched.get(target) or (root / target).read_text(encoding='utf-8')
    if text.count(old) != 1:
        raise RuntimeError('Expected exactly one match: ' + old.strip().splitlines()[0])
    patched[target] = text.replace(old, new)


replace('from contextlib import contextmanager\nimport secrets\n',
        'from contextlib import contextmanager\nimport json\nimport re\nimport secrets\n')
replace('import time\nfrom typing import Any, Dict, Optional\n',
        'import time\nimport unicodedata\nfrom typing import Any, Dict, Optional\n')

replace('@router.get("/api/mcp/servers")\n', '''def _mcp_credential_slots(name: str) -> tuple[str, str]:
    """Where *name*'s key and OAuth grant are filed: the .env key, and the token file as the least
    exact file system would match it."""
    from hermes_cli.mcp_config import _env_key_for_server
    from tools.mcp.auth.storage import _safe_filename

    grant = unicodedata.normalize("NFC", unicodedata.normalize("NFC", _safe_filename(name)).casefold())
    return _env_key_for_server(name), grant


def _names_env_key(value: Any, key: str) -> bool:
    text = json.dumps(value, default=str, ensure_ascii=False)
    return re.search(rf"(?<![A-Za-z0-9_]){re.escape(key)}(?![A-Za-z0-9_])", text) is not None


def _mcp_sign_in_running(grant: str) -> bool:
    """A browser sign-in that could still save a grant (or put back the old one) in this profile."""
    from hermes_constants import get_hermes_home, hermes_home_key
    from tui_gateway import mcp_oauth_sessions

    with _mcp_oauth_flows_lock:
        flows = list(_mcp_oauth_flows.values())
    with mcp_oauth_sessions._sessions_lock:
        flows += [record["flow"] for record in mcp_oauth_sessions._sessions.values()]
    home = hermes_home_key(get_hermes_home())
    return any(
        not flow.worker_done and hermes_home_key(flow.hermes_home) == home
        and _mcp_credential_slots(flow.server_name)[1] == grant
        for flow in flows
    )


def _mcp_secrets_written_in(entry: Any) -> set[str]:
    """The header, env, client secret and URL values kept in the config itself, not as a ${KEY}."""
    if not isinstance(entry, dict):
        return set()
    values = [value for field in ("headers", "env") if isinstance(entry.get(field), dict) for value in entry[field].values()]
    if isinstance(entry.get("oauth"), dict):
        values.append(entry["oauth"].get("client_secret"))
    url = str(entry.get("url") or "")
    if "@" in url or "?" in url:
        values.append(url)
    return {str(value) for value in values if value not in (None, "") and "${" not in str(value)}


def _mcp_credentials_to_drop(after: dict[str, dict], *, new_key_for: Optional[str] = None,
                             explicit: bool = False, signed_in: bool = False) -> list[tuple]:
    """Check that saving *after* as the profile's servers gives no added name another's credentials.

    Raises 409 before anything is written. Returns ``(name, env key or None, drop the grant)`` for
    each removed server, leaving out what a remaining server, a plugin or the rest of the config
    still uses. Unless the removal is *explicit*, a server whose credentials would go is refused.
    *signed_in* is an added server whose own sign-in has just finished, so its grant is expected.
    Servers that already share a name's storage are left as they are. Call inside
    ``config_write_scope``.
    """
    from hermes_cli.config import load_env, read_raw_config
    from hermes_cli.mcp_config import _get_mcp_servers
    from tools.mcp.auth import HermesTokenStorage
    from tui_gateway.mcp_rpc_helpers import server_configs_with_sources

    # The raw file, because the merged config has every ${KEY} already replaced by its value.
    config = read_raw_config()
    own = config.pop("mcp_servers", None)
    own = {str(name): entry for name, entry in own.items()} if isinstance(own, dict) else {}
    before = {**own, **{str(name): own.get(str(name), entry) for name, entry in _get_mcp_servers().items()}}
    after = {str(name): entry for name, entry in after.items()}
    from_plugins, owners = server_configs_with_sources({})
    env = load_env()

    def refuse(reason: str) -> None:
        raise HTTPException(status_code=409, detail=f"{reason} Nothing was changed.")

    for name in after:
        if name in before:
            continue
        key, grant = _mcp_credential_slots(name)
        if name in from_plugins:
            refuse(f"Server '{name}' is provided by plugin '{owners.get(name)}' and cannot be modified.")
        for other in {**before, **after, **from_plugins}:
            if other != name and (key == (slots := _mcp_credential_slots(other))[0] or grant == slots[1]):
                refuse(f"'{name}' would share its saved sign-in with '{other}'. Choose a name that "
                       "differs in its English letters or digits.")
        others = [config, from_plugins,
                  *(entry for servers in (before, after) for other, entry in servers.items() if other != name)]
        if _names_env_key(others, key):
            refuse(f"The saved key for '{name}' ({key}) is used elsewhere in this profile. Choose another name.")
        if signed_in:
            continue
        if name != new_key_for and env.get(key) and _names_env_key(after[name], key):
            refuse(f"A key is already saved for '{name}' ({key}). Choose another name, or remove that key first.")
        storage = HermesTokenStorage(name)
        if storage.has_cached_tokens() or any(storage.credential_stamp()):
            refuse(f"A sign-in from an earlier '{name}' is still saved. Choose another name, or clear it "
                   "with `hermes mcp logout` first.")
        if _mcp_sign_in_running(grant):
            refuse(f"A sign-in for '{name}' is still running. Finish or cancel it first.")

    remaining = {**{name: entry for name, entry in before.items() if name not in own}, **from_plugins, **after}
    grants = {_mcp_credential_slots(name)[1] for name in remaining}
    kept = [config, from_plugins,
            *(entry for servers in (before, after) for name, entry in servers.items() if name in remaining)]
    written = set().union(*(_mcp_secrets_written_in(entry) for entry in after.values()))
    drops = []
    for name, entry in own.items():
        if name in after or not isinstance(entry, dict):
            continue
        key, grant = _mcp_credential_slots(name)
        if _mcp_sign_in_running(grant):
            refuse(f"A sign-in for '{name}' is still running. Finish or cancel it first.")
        # Only a key this server was set up to use is known to be its own.
        drop_key = key in env and _names_env_key(entry, key) and not _names_env_key(kept, key)
        if not explicit:
            storage = HermesTokenStorage(name)
            grant_stored = grant not in grants and (storage.has_cached_tokens() or any(storage.credential_stamp()))
            if drop_key or grant_stored or _mcp_secrets_written_in(entry) - written:
                refuse(f"'{name}' has saved credentials and is missing from this list. Load the list again, "
                       "or remove that server by itself first.")
        if drop_key:
            env_write_allowed_or_409(key, "remove")
        drops.append((name, key if drop_key else None, grant not in grants))
    return drops


def _drop_mcp_credentials(drops: list[tuple]) -> dict[str, Any]:
    """Delete removed servers' credentials as ``hermes mcp remove`` does, and their own .env key. The
    servers are gone already, so a failure is reported; what stays is refused to a later server."""
    from hermes_cli.config import remove_env_value
    from tools.mcp.auth import HermesTokenStorage
    from tools.mcp.auth.coordinator import get_manager

    complete = True
    for name, key, drop_grant in drops:
        try:
            if key:
                remove_env_value(key, only_if_stored=True)
            if drop_grant:
                get_manager().remove(name)
                HermesTokenStorage(name).forget_configured_client()
        except Exception as exc:
            complete = False
            _log.warning("Could not clear saved credentials of a removed MCP server: %s", type(exc).__name__)
    return {"ok": True} if complete else {"ok": True, "credentials_removed": False}


def claim_mcp_name(name: str, server_config: dict, *, new_key: bool = False, signed_in: bool = False) -> None:
    """The same check for a chat's connection card, which saves servers without these routes. Raises
    ``ValueError``, whose text the card shows. Call inside ``config_write_scope``."""
    from hermes_cli.mcp_config import _get_mcp_servers

    servers = _get_mcp_servers()
    if name in servers:
        raise ValueError(f"A server named '{name}' was added in the meantime. Nothing was changed.")
    try:
        _mcp_credentials_to_drop(
            {**servers, name: server_config}, new_key_for=name if new_key else None, signed_in=signed_in)
    except HTTPException as exc:
        raise ValueError(exc.detail) from exc


def _save_new_mcp_server(name: str, server_config: dict, bearer_token: Optional[str]) -> bool:
    """Save the key, then the server; a server that isn't saved leaves the key as it was."""
    from hermes_cli.config import load_env, remove_env_value, save_env_value
    from hermes_cli.mcp_config import _env_key_for_server, _save_bearer_auth_token, _save_mcp_server

    if bearer_token is None:
        return _save_mcp_server(name, server_config)
    key = _env_key_for_server(name)
    env_write_allowed_or_409(key, "set")
    previous = load_env().get(key)
    saved = False
    try:
        server_config["headers"] = _save_bearer_auth_token(name, bearer_token)
        saved = _save_mcp_server(name, server_config)
    finally:
        if not saved:
            if previous is None:
                remove_env_value(key, only_if_stored=True)
            else:
                save_env_value(key, previous)
    return saved


@router.get("/api/mcp/servers")
''')

replace('''    from hermes_cli.mcp_config import (
        _env_key_for_server, _get_mcp_servers, _save_bearer_auth_token, _save_mcp_server, record_mcp_install,
    )
''', '''    from hermes_cli.mcp_config import _get_mcp_servers, record_mcp_install
''')
replace('''            if bearer_token is not None:
                env_write_allowed_or_409(_env_key_for_server(name), "set")
                server_config["headers"] = _save_bearer_auth_token(name, bearer_token)
            return _save_mcp_server(name, server_config)
''', '''            _mcp_credentials_to_drop(
                {**config_servers, name: server_config}, new_key_for=name if bearer_token is not None else None)
            return _save_new_mcp_server(name, server_config, bearer_token)
''')
replace('''            return _replace_mcp_servers(body.servers)
''', '''            _mcp_credentials_to_drop(body.servers)
            return _replace_mcp_servers(body.servers)
''')
replace('''                    return False, [f"Server '{name}' is provided by plugin '{plugin}' and cannot be modified"]
''', '''                    raise HTTPException(
                        status_code=409, detail=f"Server '{name}' is provided by plugin '{plugin}' and cannot be modified",
                    )
''')
replace('''            return _remove_mcp_server(name)

    if not await asyncio.to_thread(_run):
        raise HTTPException(status_code=404, detail=f"Server '{name}' not found")
    return {"ok": True}
''', '''            drops = _mcp_credentials_to_drop({other: cfg for other, cfg in config_servers.items() if other != name}, explicit=True)
            return _drop_mcp_credentials(drops) if _remove_mcp_server(name) else None

    result = await asyncio.to_thread(_run)
    if result is None:
        raise HTTPException(status_code=404, detail=f"Server '{name}' not found")
    return result
''')

# A card that installs a server: refused before the server is contacted, and again as it is saved,
# because the config may have changed while it was being tried.
target = 'tools/connectors/mcp_ops.py'
replace('''    cleaned_env = validate_env_writable(submitted_env)
    probed = _probe_with_submitted_env(server_name, cfg, cleaned_env)
    commit_env_secrets(cleaned_env)
    with config_write_scope(None):
''', '''    from hermes_cli.mcp_config import _env_key_for_server
    from hermes_cli.web_routers.mcp import claim_mcp_name

    cleaned_env = validate_env_writable(submitted_env)
    adds = server_name not in _get_mcp_servers()
    new_key = _env_key_for_server(server_name) in cleaned_env
    if adds:
        with config_write_scope(None):
            claim_mcp_name(server_name, cfg, new_key=new_key)
    probed = _probe_with_submitted_env(server_name, cfg, cleaned_env)
    with config_write_scope(None):
        if adds:
            claim_mcp_name(server_name, cfg, new_key=new_key)
        commit_env_secrets(cleaned_env)
''')

target = 'tools/connectors/mcp_oauth.py'
replace('from contextlib import suppress\n', 'from contextlib import nullcontext, suppress\n')
replace('''# One lock orders a cancel against the commit,''', '''class NameTaken(AttemptCanceled):
    """The name this attempt would add came to clash while the user signed in; nothing is kept."""


# One lock orders a cancel against the commit,''')
replace('''def _commit(server_name: str, cfg: dict, on_commit: Optional[Callable[[], None]], flow=None) -> None:
    from hermes_cli.mcp_config import _save_mcp_server

    with _COMMIT_GUARD:
        if flow is not None and getattr(flow, "cancelled", False):
            raise AttemptCanceled("canceled")
''', '''def _claim_new_server(server_name: str, cfg: dict, env: Optional[dict[str, str]], hermes_home: str) -> bool:
    """Refuse an install whose name would use another server's credentials. False when the server is
    already configured, so nothing is added."""
    from hermes_cli.mcp_config import _env_key_for_server, _get_mcp_servers
    from hermes_cli.web_routers._common import config_write_scope
    from hermes_cli.web_routers.mcp import claim_mcp_name

    with _COMMIT_GUARD:
        older = _ACTIVE.get((hermes_home, server_name))
    # A card tried again replaces its own unfinished attempt, whose half-written files are not an
    # earlier server's: that attempt passed this check when it began.
    retry = older is not None and not older.worker_done and getattr(older, "adds_server", False)
    with config_write_scope(None):
        if server_name in _get_mcp_servers():
            return False
        claim_mcp_name(server_name, cfg, new_key=_env_key_for_server(server_name) in (env or {}), signed_in=retry)
    return True


def _commit(server_name: str, cfg: dict, on_commit: Optional[Callable[[], None]], flow=None) -> None:
    from hermes_cli.mcp_config import _save_mcp_server
    from hermes_cli.web_routers._common import config_write_scope

    adds = getattr(flow, "adds_server", False)
    with _COMMIT_GUARD, config_write_scope(None) if adds else nullcontext():
        if flow is not None and getattr(flow, "cancelled", False):
            raise AttemptCanceled("canceled")
        if adds:
            from hermes_cli.web_routers.mcp import claim_mcp_name

            try:
                claim_mcp_name(server_name, cfg, signed_in=True)
            except ValueError as exc:
                raise NameTaken(str(exc)) from exc
''')
replace('''    flow = DashboardOAuthFlow(
        flow_id=secrets.token_urlsafe(24), server_name=server_name,
        hermes_home=hermes_home, redirect_uri="", reconnect_live=False)
''', '''    adds_server = _claim_new_server(server_name, cfg, env, hermes_home)
    flow = DashboardOAuthFlow(
        flow_id=secrets.token_urlsafe(24), server_name=server_name,
        hermes_home=hermes_home, redirect_uri="", reconnect_live=False)
    flow.adds_server = adds_server
''')

for name, text in patched.items():
    compile(text, name, 'exec')
for name, text in patched.items():
    (root / name).write_text(text, encoding='utf-8')
    print('verified', name, sha256(text.encode()).hexdigest())
