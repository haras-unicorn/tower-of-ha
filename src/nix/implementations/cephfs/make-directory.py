# NOTE: in Python, because libcephfs has bindings only for C, C++ and Python,
# and cephfs-shell, which wraps them, breaks on the cmd2 of NixOS 26.11; it
# makes the directory of a mount and its parents, and succeeds when it is
# there already, so a mount that makes a parent at the same time only makes
# this one fail and run again

import sys

import cephfs

directory = sys.argv[1]
mode = int(sys.argv[2], 8)

filesystem = cephfs.LibCephFS()
filesystem.conf_read_file()
filesystem.mount()
try:
  filesystem.stat(directory)
except cephfs.ObjectNotFound:
  filesystem.mkdirs(directory, mode)
finally:
  filesystem.shutdown()
