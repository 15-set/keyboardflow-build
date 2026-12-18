#!/usr/bin/env python3
"""Validate the Theos RootHide package and make a Sileo-friendly gzip deb."""

from __future__ import annotations

import bz2
import gzip
import io
import lzma
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import struct
import subprocess
import tarfile


ROOT = Path(__file__).resolve().parents[1]
EXPECTED_BINARIES = {
    "KeyboardFlowSpringBoard.dylib",
    "KeyboardFlowClient.dylib",
    "KeyboardFlowPrefs",
}
EXPECTED_CLIENT_BUNDLES = {
    "com.tencent.xin",
    "com.tencent.wetype.keyboard",
}


def ar_entries(raw: bytes) -> tuple[list[str], dict[str, bytes]]:
    if raw[:8] != b"!<arch>\n":
        raise SystemExit("Not a Debian ar archive")
    position = 8
    order: list[str] = []
    members: dict[str, bytes] = {}
    while position + 60 <= len(raw):
        header = raw[position : position + 60]
        name = header[:16].decode().strip().rstrip("/")
        size = int(header[48:58].decode().strip())
        members[name] = raw[position + 60 : position + 60 + size]
        order.append(name)
        position += 60 + size + (size % 2)
    return order, members


def decompress(blob: bytes) -> bytes:
    if blob[:2] == b"\x1f\x8b":
        return gzip.decompress(blob)
    if blob[:6] == b"\xfd7zXZ\x00":
        return lzma.decompress(blob, format=lzma.FORMAT_XZ)
    if blob[:3] == b"BZh":
        return bz2.decompress(blob)
    if blob[:4] == b"\x28\xb5\x2f\xfd":
        return subprocess.run(
            ["zstd", "-d", "-c"], input=blob, capture_output=True, check=True
        ).stdout
    if blob[:3] == b"\x5d\x00\x00":
        return lzma.decompress(blob, format=lzma.FORMAT_ALONE)
    if len(blob) > 262 and blob[257:262] == b"ustar":
        return blob
    raise SystemExit(f"Unknown tar compression: {blob[:12].hex()}")


def find_member(order: list[str], stem: str) -> str:
    suffixes = (".gz", ".xz", ".zst", ".bz2", ".lzma", "")
    for suffix in suffixes:
        candidate = stem + suffix
        if candidate in order:
            return candidate
    raise SystemExit(f"Missing {stem}; ar members: {order}")


def thin_images(blob: bytes) -> list[tuple[int, int, int, bytes]]:
    """Return cputype, cpusubtype, file offset and thin Mach-O bytes."""
    magic = blob[:4]
    if magic in (b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca"):
        endian = ">" if magic == b"\xca\xfe\xba\xbe" else "<"
        count = struct.unpack_from(endian + "I", blob, 4)[0]
        images = []
        for index in range(count):
            cputype, cpusubtype, offset, size, _ = struct.unpack_from(
                endian + "IIIII", blob, 8 + index * 20
            )
            images.append((cputype, cpusubtype, offset, blob[offset : offset + size]))
        return images
    if magic in (b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf"):
        endian = "<" if magic == b"\xcf\xfa\xed\xfe" else ">"
        cputype, cpusubtype = struct.unpack_from(endian + "II", blob, 4)
        return [(cputype, cpusubtype, 0, blob)]
    raise SystemExit(f"Unknown Mach-O magic: {magic.hex()}")


def validate_binary(name: str, blob: bytes) -> None:
    images = thin_images(blob)
    subtypes = {sub & 0xFF for cpu, sub, _, _ in images if cpu & 0x01000000}
    if not {0, 2}.issubset(subtypes):
        raise SystemExit(f"{name}: expected arm64 and arm64e, got {subtypes}")

    for cpu, sub, _, image in images:
        if not (cpu & 0x01000000):
            continue
        if (sub & 0xFF) == 2 and not (sub & 0x80000000):
            raise SystemExit(f"{name}: arm64e uses legacy ABI v1")
        if image[:4] != b"\xcf\xfa\xed\xfe":
            raise SystemExit(f"{name}: expected little-endian 64-bit Mach-O")
        command_count = struct.unpack_from("<I", image, 16)[0]
        offset = 32
        has_code_signature = False
        for _ in range(command_count):
            command, command_size = struct.unpack_from("<II", image, offset)
            if command_size < 8:
                raise SystemExit(f"{name}: invalid load command size")
            if command == 0x1D:  # LC_CODE_SIGNATURE
                has_code_signature = True
            offset += command_size
        if not has_code_signature:
            raise SystemExit(f"{name}: missing LC_CODE_SIGNATURE")
    print(f"OK binary {name}: arm64 + arm64e(ABI v2), signature block present")


def normalize_tar(blob: bytes) -> bytes:
    source = tarfile.open(fileobj=io.BytesIO(blob))
    output = io.BytesIO()
    with tarfile.open(fileobj=output, mode="w", format=tarfile.USTAR_FORMAT) as target:
        for member in source.getmembers():
            member.mtime = 0
            member.uid = member.gid = 0
            member.uname = member.gname = ""
            if member.isfile():
                target.addfile(member, io.BytesIO(source.extractfile(member).read()))
            else:
                target.addfile(member)
    return output.getvalue()


def ar_entry(name: str, blob: bytes) -> bytes:
    header = "%-16s%-12d%-6d%-6d%-8o%-10d`\n" % (
        name + "/",
        0,
        0,
        0,
        0o644,
        len(blob),
    )
    if len(header) != 60:
        raise AssertionError(header)
    return header.encode() + blob + (b"\n" if len(blob) % 2 else b"")


def package_staging_directory() -> Path:
    """Create an intermediate deb using only Python and Theos' staging tree."""
    staging = ROOT / ".theos" / "_"
    debian = staging / "DEBIAN"
    if not (debian / "control").is_file():
        raise SystemExit("No packages/*.deb and no valid .theos/_/DEBIAN/control")

    def metadata(member: tarfile.TarInfo) -> tarfile.TarInfo:
        member.mtime = 0
        member.uid = member.gid = 0
        member.uname = member.gname = ""
        return member

    control_buffer = io.BytesIO()
    with tarfile.open(fileobj=control_buffer, mode="w", format=tarfile.USTAR_FORMAT) as archive:
        archive.add(debian, arcname=".", recursive=True, filter=metadata)

    data_buffer = io.BytesIO()
    with tarfile.open(fileobj=data_buffer, mode="w", format=tarfile.USTAR_FORMAT) as archive:
        for child in staging.iterdir():
            if child.name == "DEBIAN":
                continue
            archive.add(child, arcname="./" + child.name, recursive=True, filter=metadata)

    packages = ROOT / "packages"
    packages.mkdir(exist_ok=True)
    output = packages / "staged.deb"
    raw = b"!<arch>\n" + ar_entry("debian-binary", b"2.0\n")
    raw += ar_entry("control.tar.gz", gzip.compress(control_buffer.getvalue(), 9, mtime=0))
    raw += ar_entry("data.tar.gz", gzip.compress(data_buffer.getvalue(), 9, mtime=0))
    output.write_bytes(raw)
    return output


def main() -> None:
    packages = sorted((ROOT / "packages").glob("*.deb"), key=os.path.getmtime)
    if not packages:
        packages = [package_staging_directory()]
    source_path = packages[-1]
    raw = source_path.read_bytes()
    order, members = ar_entries(raw)
    control_name = find_member(order, "control.tar")
    data_name = find_member(order, "data.tar")
    control_tar = tarfile.open(fileobj=io.BytesIO(decompress(members[control_name])))
    data_tar = tarfile.open(fileobj=io.BytesIO(decompress(members[data_name])))

    control_names = control_tar.getnames()
    control_member = "./control" if "./control" in control_names else "control"
    control_text = control_tar.extractfile(control_member).read().decode()
    postinst_name = "./postinst" if "./postinst" in control_names else "postinst"
    if postinst_name not in control_names:
        raise SystemExit("Missing postinst maintainer script")
    if not (control_tar.getmember(postinst_name).mode & 0o111):
        raise SystemExit("postinst is not executable")
    if "Package: com.colorblack.keyboardflow" not in control_text:
        raise SystemExit("Unexpected package identifier")
    if "ws.hbang.common" in control_text:
        raise SystemExit("Unexpected Cephei dependency")
    version_match = re.search(r"^Version:\s*(\S+)", control_text, re.MULTILINE)
    if not version_match:
        raise SystemExit("Missing package version")
    version = version_match.group(1)
    architecture_match = re.search(r"^Architecture:\s*(\S+)", control_text, re.MULTILINE)
    if not architecture_match or architecture_match.group(1) != "iphoneos-arm64e":
        raise SystemExit("RootHide packages must use Architecture: iphoneos-arm64e")
    architecture = architecture_match.group(1)

    found_binaries = set()
    payload: dict[str, tuple[tarfile.TarInfo, bytes]] = {}
    filters: dict[str, str] = {}
    for member in data_tar.getmembers():
        path = PurePosixPath(member.name)
        if member.isfile():
            blob = data_tar.extractfile(member).read()
            payload[member.name] = (member, blob)
            if path.name in EXPECTED_BINARIES:
                found_binaries.add(path.name)
                validate_binary(path.name, blob)
            if path.suffix == ".plist" and path.name.startswith("KeyboardFlow"):
                filters[path.name] = blob.decode()
        normalized = member.name[2:] if member.name.startswith("./") else member.name
        if normalized and normalized != "Library":
            if not normalized.startswith("Library/"):
                raise SystemExit(f"Non-RootHide payload path: {member.name}")

    missing = EXPECTED_BINARIES - found_binaries
    if missing:
        raise SystemExit(f"Missing binaries: {sorted(missing)}")

    springboard_filter = filters.get("KeyboardFlowSpringBoard.plist", "")
    client_filter = filters.get("KeyboardFlowClient.plist", "")
    if "com.apple.SpringBoard" not in springboard_filter:
        raise SystemExit("SpringBoard filter is missing its target")
    if "com.apple.UIKit" in springboard_filter + client_filter:
        raise SystemExit("Global UIKit injection is forbidden for this package")
    client_bundles = set(re.findall(r'"(com\.tencent\.[^"]+)"', client_filter))
    if client_bundles != EXPECTED_CLIENT_BUNDLES:
        raise SystemExit(f"Unexpected client filter: {client_bundles}")

    dist = ROOT / "dist"
    modules = dist / "modules"
    if dist.exists():
        shutil.rmtree(dist)
    modules.mkdir(parents=True)
    for name, (_, blob) in payload.items():
        relative = PurePosixPath(name)
        parts = relative.parts
        if parts and parts[0] == ".":
            relative = PurePosixPath(*parts[1:])
        target = modules / Path(*relative.parts)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(blob)

    rebuilt = b"!<arch>\n" + ar_entry("debian-binary", b"2.0\n")
    rebuilt += ar_entry(
        "control.tar.gz",
        gzip.compress(normalize_tar(decompress(members[control_name])), 9, mtime=0),
    )
    rebuilt += ar_entry(
        "data.tar.gz",
        gzip.compress(normalize_tar(decompress(members[data_name])), 9, mtime=0),
    )
    output = dist / f"com.colorblack.keyboardflow_{version}_{architecture}.deb"
    output.write_bytes(rebuilt)

    check_order, check_members = ar_entries(output.read_bytes())
    if check_order != ["debian-binary", "control.tar.gz", "data.tar.gz"]:
        raise SystemExit(f"Invalid rebuilt ar order: {check_order}")
    if check_members["debian-binary"] != b"2.0\n":
        raise SystemExit("Invalid debian-binary member")
    print(f"OK package {output} ({len(rebuilt)} bytes)")
    print(control_text)


if __name__ == "__main__":
    main()
