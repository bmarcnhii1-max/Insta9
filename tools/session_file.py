"""Prepare an Insta9 first-login file offline. Only use your own session."""
import getpass
import json
import os
from pathlib import Path
import re
import sys
from urllib.parse import unquote
import warnings


def normalize(data):
    if not isinstance(data, dict):
        raise ValueError
    auth = data.get("authorization_data", data)
    if not isinstance(auth, dict):
        raise ValueError
    token = auth.get("sessionid")
    if not isinstance(token, str) or len(token) > 4096 or re.search(r"%(?![a-fA-F0-9]{2})", token):
        raise ValueError
    decoded = unquote(token, errors="strict")
    match = re.fullmatch(r"([1-9][0-9]{0,19}):[A-Za-z0-9._~:+/=-]+", decoded)
    if not match or str(auth.get("ds_user_id", match[1])) != match[1]:
        raise ValueError
    return {"authorization_data": {"sessionid": token, "ds_user_id": match[1]}}


def main():
    if len(sys.argv) > 2 or sys.argv[1:] in (["-h"], ["--help"]):
        print("python session_file.py [input.json]  |  Never pass a session ID as an argument.")
        return 0 if len(sys.argv) == 2 else 2
    target = Path("insta9-session.json")
    try:
        if len(sys.argv) == 2:
            source = Path(sys.argv[1])
            if source.suffix.lower() != ".json" or not source.is_file() or source.stat().st_size > 1048576:
                raise ValueError
            data = json.loads(source.read_text(encoding="utf-8-sig"))
        else:
            if not sys.stdin.isatty():
                raise ValueError
            with warnings.catch_warnings():
                warnings.simplefilter("error", getpass.GetPassWarning)
                token = getpass.getpass("Your sessionid (hidden) / Ваша сессия (скрыто): ")
            data = {"sessionid": token.strip()}
        payload = json.dumps(normalize(data)).encode("utf8")
        fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_BINARY", 0), 0o600)
        try:
            with os.fdopen(fd, "wb") as out:
                out.write(payload)
        except BaseException:
            target.unlink()
            raise
    except FileExistsError:
        print("insta9-session.json already exists / Файл уже существует.", file=sys.stderr)
        return 1
    except (ValueError, OSError, EOFError, KeyboardInterrupt, RecursionError, getpass.GetPassWarning):
        print("Check input, terminal and folder permissions / Проверьте ввод, терминал и права на папку.", file=sys.stderr)
        return 1
    print("Created insta9-session.json. Keep private! / Файл создан. Никому не передавайте его!")
    return 0


if __name__ == "__main__":
    sys.exit(main())
