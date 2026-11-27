# SPDX-License-Identifier: GPL-2.0-or-later
# FEL debug session: hand the console to the host over fastboot.
#   fastboot oem run:<cmd>   /   fastboot oem console
echo '== FEL debug session: fastboot on the micro-USB port =='
fastboot usb 0
