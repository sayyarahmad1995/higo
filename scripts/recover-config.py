#!/usr/bin/env python3
"""Copy the deployment template and recover existing local container values.
Never print secrets, overwrite a populated file, or change Docker state.
"""
import json
import os
from pathlib import Path
import subprocess
import sys
from urllib.parse import urlsplit, urlunsplit

ROOT = Path(__file__).resolve().parents[1]

def inspect(name):
    return json.loads(subprocess.check_output(["docker", "inspect", name]))[0]

def environment(container):
    return dict(item.split("=", 1) for item in container["Config"]["Env"])

def database_url(value, database):
    u = urlsplit(value)
    if u.scheme not in ("postgres", "postgresql") or not u.username or not u.password or u.path != "/" + database:
        raise ValueError("Unexpected database URL; configure manually")
    return urlunsplit((u.scheme, u.netloc.rsplit("@", 1)[0] + "@postgres:5432", u.path, u.query, ""))

def literal(value):
    if any(c in value for c in ("'", "\\", "\n", "\r")):
        raise ValueError("A configuration value requires manual Compose quoting")
    return "'" + value + "'"

def main():
    os.umask(0o077)
    target = ROOT / ".env"
    template = (ROOT / ".env.example").read_text()
    if target.exists() and (target.is_symlink() or target.read_text() != template):
        raise SystemExit("Existing populated .env preserved; configure it manually.")
    if sys.argv[1:] == ["--inspect-stdin"]:
        db, core, admin = json.load(sys.stdin)
        expected = ("/higo-shared-db-postgres-1", "/higo-core-core-1", "/higo-admin-shared-admin-1")
        if tuple(item["Name"] for item in (db, core, admin)) != expected:
            raise ValueError("Unexpected source containers")
    elif not sys.argv[1:]:
        db = inspect("higo-shared-db-postgres-1")
        core = inspect("higo-core-core-1")
        admin = inspect("higo-admin-shared-admin-1")
    else:
        raise ValueError("Unknown recovery option")
    d, c, a = map(environment, (db, core, admin))
    mounts = [m for m in db["Mounts"] if m["Destination"] == "/var/lib/postgresql/data" and m["Type"] == "volume"]
    if len(mounts) != 1:
        raise ValueError("Expected exactly one existing named database volume")
    if c.get("HIGO_CORE_GEO_READ_TOKEN", "") != a.get("HIGO_CORE_GEO_READ_TOKEN", "") or c.get("HIGO_CORE_GEO_WRITE_TOKEN", "") != a.get("HIGO_CORE_GEO_WRITE_TOKEN", ""):
        raise ValueError("Core and Admin geography tokens do not match")
    values = {
        "CORE_SOURCE_DIR": "../higo-backend-v2",
        "ADMIN_SOURCE_DIR": "../higo-admin",
        "DB_VOLUME": mounts[0]["Name"],
        "DB_NAME": d["POSTGRES_DB"],
        "DB_INFRA_USER": d["POSTGRES_USER"],
        "DB_INFRA_PASSWORD": d["POSTGRES_PASSWORD"],
        "CORE_DATABASE_URL": database_url(c["DATABASE_URL"], d["POSTGRES_DB"]),
        "ADMIN_DATABASE_URL": database_url(a["DATABASE_URL"], d["POSTGRES_DB"]),
        "OTP_KEY": c["HIGO_OTP_KEY"],
        "DOCUMENT_ENCRYPTION_KEY": c.get("HIGO_DRIVER_DOCUMENT_KEY", ""),
        "GEOGRAPHY_ENABLED": a.get("HIGO_GEOGRAPHY_DEV_ENABLED", "false"),
        "GEO_READ_TOKEN": c.get("HIGO_CORE_GEO_READ_TOKEN", ""),
        "GEO_WRITE_TOKEN": c.get("HIGO_CORE_GEO_WRITE_TOKEN", ""),
        "MAPS_BROWSER_KEY": a.get("HIGO_GOOGLE_MAPS_BROWSER_KEY", ""),
        "NOMINATIM_URL": a.get("HIGO_NOMINATIM_URL", ""),
        "NOMINATIM_USER_AGENT": a.get("HIGO_NOMINATIM_USER_AGENT", ""),
        "REVIEW_READ_TOKEN": a.get("HIGO_CORE_REVIEW_READ_TOKEN", ""),
        "REVIEW_WRITE_TOKEN": a.get("HIGO_CORE_REVIEW_DECIDE_TOKEN", ""),
    }
    lines = []
    for line in template.splitlines():
        key = line.partition("=")[0]
        lines.append(key + "=" + literal(values[key]) if key in values else line)
    result = "\n".join(lines) + "\n"
    # Exclusive staging avoids truncating a configuration on failed recovery.
    stage = ROOT / ".env.recovery"
    with stage.open("x") as stream:
        stream.write(result)
    if target.exists() and target.read_text() != template:
        raise SystemExit("Configuration changed during recovery; protected staging file retained.")
    stage.replace(target)
    target.chmod(0o600)
    print("Configuration recovered. Review source paths and ports; no containers changed.")

if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError):
        raise SystemExit("Recovery failed; check existing containers and configuration manually. No credentials printed.")
