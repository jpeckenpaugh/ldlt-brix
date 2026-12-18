Option A — Run prebuilt Bash on Brix Linux 6.19.14

Can Brix run a third-party ARM Linux executable without rebuilding the kernel, root filesystem, or Rust emulator? GNU Bash is a useful first test because the existing BusyBox shell can launch it and remain available if it fails.

Candidate binary

Use Debian Bookworm’s bash-static package for armel. It contains /bin/bash-static.

Brix models a 32-bit ARMv7-A processor running A32 instructions. Its Linux 6.19 configuration disables VFP and NEON. Debian’s soft-float armel build is a promising match. Static linking also avoids having to install Debian’s dynamic loader and shared libraries in the guest.

Status — The package is available. Execution on Brix remains unverified.

Delivery through the existing share

On the build host, download and extract the Debian package. Use file and readelf to check for a statically linked, little-endian, 32-bit ARM EABI executable.

In the Brix repository, copy the executable to share/bin/bash with mode 755. Repack the browser share from the repository root.

python3 scripts/pack-share.py --dir share --out web/linux/share.bin

In the browser, serve the updated assets, select Linux 6.19.14, and cold-boot the guest. A saved snapshot may contain an older share. Linux mounts the read-only archive at /mnt/share over virtio-9P.

Verify the result

Run these commands from BusyBox. The second command exercises a Bash array and exits back to the original shell.

/mnt/share/bin/bash --version
/mnt/share/bin/bash --noprofile --norc -c 'a=(one two); echo "${a[1]}"'

A passing test prints the Bash version and then two. To try an interactive session, run /mnt/share/bin/bash --noprofile --norc. Type exit to return to BusyBox.

If direct execution fails, copy the binary to /bin/bash, set its executable bit, and retry. This helps isolate share-related issues. If the guest reports an illegal instruction, check the failing instruction against Brix’s A32 support. A custom soft-float A32 build is the fallback.

A successful test validates this binary and the delivery path. The same workflow can then be used to evaluate other standalone ARM tools.
