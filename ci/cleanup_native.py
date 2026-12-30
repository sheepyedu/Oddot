"""Clean a private native-test HOME without walking into Xcode's mounted tools."""
import os
from pathlib import Path
import re
import sys


METAL = Path("home/Library/Developer/DVTDownloads/MetalToolchain/mounts")


def cleanup(root):
    root = Path(root)
    if root.is_symlink() or os.path.ismount(root) or not re.fullmatch(r"oddot-native\.[A-Za-z0-9]{8}", root.name):
        raise ValueError("Expected a private oddot-native scratch directory")

    def clean(folder):
        retained = False
        with os.scandir(folder) as entries:
            for entry in entries:
                if not entry.is_dir(follow_symlinks=False):
                    os.unlink(entry.path)
                    continue
                child = Path(entry.path)
                if os.path.ismount(child):
                    # Xcode owns the read-only volume and its lifetime. Never
                    # descend into a mount, detach it, or mask unrelated errors.
                    if child.parent != root / METAL or not (os.statvfs(child).f_flag & os.ST_RDONLY):
                        raise RuntimeError(f"Unexpected volume under {child}")
                    print(f"Leaving Xcode's read-only toolchain mounted at {child}")
                    retained = True
                elif clean(child):
                    retained = True
        if not retained:
            folder.rmdir()
        return retained

    clean(root)


if __name__ == "__main__":
    cleanup(sys.argv[1])
