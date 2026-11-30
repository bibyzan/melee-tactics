#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Relabel an iOS device static library as an iOS Simulator one, in place.

Dawn is only published prebuilt for iOS devices (dawn-ios-arm64). On Apple
Silicon the simulator runs the same arm64 code; what stops the link is the
platform in each object's LC_BUILD_VERSION (2, iOS) where ld wants 7 (iOS
Simulator). The two load commands are the same size, so the platform field is
rewritten where it stands and nothing else in the archive moves. vtool cannot
do this for objects with no spare load-command space, which is all of Dawn's.

Only for simulator builds: device builds link the package untouched.

    tools/ios_sim_retarget.py libwebgpu_dawn.a [more.a ...]
"""
import struct
import sys

LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_IPHONEOS = 0x25
MH_MAGIC_64 = 0xFEEDFACF
PLATFORM_IOS = 2
PLATFORM_IOSSIMULATOR = 7


def retarget_object(data, base):
    """Patch one Mach-O object starting at data[base]; the number patched."""
    magic, _cpu, _sub, _type, ncmds, _size, _flags, _res = struct.unpack_from('<8I', data, base)
    if magic != MH_MAGIC_64:
        return 0
    at = base + 32
    patched = 0
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from('<2I', data, at)
        if cmd == LC_BUILD_VERSION:
            (platform,) = struct.unpack_from('<I', data, at + 8)
            if platform == PLATFORM_IOS:
                struct.pack_into('<I', data, at + 8, PLATFORM_IOSSIMULATOR)
                patched += 1
        elif cmd == LC_VERSION_MIN_IPHONEOS:
            raise ValueError('LC_VERSION_MIN_IPHONEOS has no simulator twin of the same size')
        at += cmdsize
    return patched


def retarget_archive(path):
    with open(path, 'rb') as f:
        data = bytearray(f.read())
    if data[:8] != b'!<arch>\n':
        if retarget_object(data, 0):
            with open(path, 'wb') as f:
                f.write(data)
        return
    at = 8
    objects = patched = 0
    while at + 60 <= len(data):
        header = data[at:at + 60]
        name = header[:16].decode('ascii', 'replace').strip()
        size = int(header[48:58].decode('ascii').strip())
        body = at + 60
        # BSD ar: "#1/N" puts an N-byte name in front of the member's data.
        skip = int(name[3:]) if name.startswith('#1/') else 0
        member = body + skip
        if member + 4 <= len(data) and struct.unpack_from('<I', data, member)[0] == MH_MAGIC_64:
            objects += 1
            patched += retarget_object(data, member)
        at = body + size + (size & 1)
    with open(path, 'wb') as f:
        f.write(data)
    print(f'ios_sim_retarget: {path}: {patched} of {objects} objects relabelled for the simulator')


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    for archive in sys.argv[1:]:
        retarget_archive(archive)
