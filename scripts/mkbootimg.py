#!/usr/bin/env python3
"""Minimal Android boot image (header v0) packer for santoni.

Packs an arm64 Image.gz + appended DTB as the kernel and an optional gzip cpio
ramdisk into an Android boot image with 4096-byte pages.
"""
import argparse
import hashlib
import struct

BOOT_MAGIC = b"ANDROID!"


def int_auto(value):
    return int(value, 0)


def pad(data, page_size):
    rem = len(data) % page_size
    if rem:
        data += b"\0" * (page_size - rem)
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--kernel", required=True)
    parser.add_argument("--ramdisk")
    parser.add_argument("--cmdline", default="")
    parser.add_argument("--base", type=int_auto, default=0x80000000)
    parser.add_argument("--kernel_offset", type=int_auto, default=0x00008000)
    parser.add_argument("--ramdisk_offset", type=int_auto, default=0x01000000)
    parser.add_argument("--second_offset", type=int_auto, default=0x00f00000)
    parser.add_argument("--tags_offset", type=int_auto, default=0x00000100)
    parser.add_argument("--pagesize", type=int, default=4096)
    parser.add_argument("--header_version", type=int, default=0)
    parser.add_argument("--os_version", type=int_auto, default=0)
    parser.add_argument("--name", default="")
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    kernel = open(args.kernel, "rb").read()
    ramdisk = open(args.ramdisk, "rb").read() if args.ramdisk else b""
    second = b""
    cmdline = args.cmdline.encode("utf-8")
    if len(cmdline) >= 512:
        raise SystemExit("cmdline too long for boot image v0 (max 511 bytes)")

    page_size = args.pagesize
    kernel_addr = args.base + args.kernel_offset
    ramdisk_addr = args.base + args.ramdisk_offset
    second_addr = args.base + args.second_offset
    tags_addr = args.base + args.tags_offset

    digest = hashlib.sha1()
    digest.update(kernel)
    digest.update(ramdisk)
    digest.update(second)
    image_id = digest.digest() + b"\0" * 20

    header = struct.pack(
        "<8s10I16s512s32s1024s",
        BOOT_MAGIC,
        len(kernel),
        kernel_addr,
        len(ramdisk),
        ramdisk_addr,
        len(second),
        second_addr,
        tags_addr,
        page_size,
        args.header_version,
        args.os_version,
        args.name.encode("utf-8")[:16].ljust(16, b"\0"),
        cmdline.ljust(512, b"\0"),
        image_id,
        b"\0" * 1024,
    )
    if args.header_version != 0:
        raise SystemExit("only boot image header v0 is supported")

    with open(args.output, "wb") as out:
        out.write(pad(header, page_size))
        out.write(pad(kernel, page_size))
        if ramdisk:
            out.write(pad(ramdisk, page_size))
        if second:
            out.write(pad(second, page_size))


if __name__ == "__main__":
    main()
