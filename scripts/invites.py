"""Create local distribution codes and a hash-only CloudBase import."""
import argparse
import base64
import hashlib
import secrets
from pathlib import Path


def generate(directory: Path, count: int) -> None:
    if not 1 <= count <= 500:
        raise ValueError("一次可生成 1 到 500 个邀请码")
    directory.mkdir(parents=True, exist_ok=False, mode=0o700)
    with (directory / 'codes.txt').open('x', encoding='ascii') as codes, (
        directory / 'import.sql'
    ).open('x', encoding='ascii') as sql:
        for _ in range(count):
            code = base64.b32encode(secrets.token_bytes(15)).decode('ascii')
            digest = hashlib.sha256(code.encode('ascii')).hexdigest()
            codes.write('-'.join(code[i:i+4] for i in range(0, 24, 4)) + '\n')
            sql.write("insert into tasklens_private.invites(code_hash) "
                      f"values ('{digest}') on conflict do nothing;\n")


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('--count', type=int, default=10)
    args = parser.parse_args()
    generate(args.directory, args.count)
