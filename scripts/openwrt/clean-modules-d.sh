#!/bin/sh
# Remove /etc/modules.d entries whose .ko is not present in the installed
# kernel module tree (OpenWrt rootfs metadata can reference modules that this
# kernel does not build; kmodloader would otherwise log failures on every boot).
K="${1:-/lib/modules/7.3.11-chewy}"
kept=0
dropped=0
for f in /etc/modules.d/*; do
	[ -f "$f" ] || continue
	tmp="/tmp/modclean.$$"
	: > "$tmp"
	changed=0
	while IFS= read -r line || [ -n "$line" ]; do
		name="${line%% *}"
		[ -n "$name" ] || continue
		# Kernel module filenames use hyphens (venus-core.ko) while
		# /etc/modules.d and kmodloader use underscores (venus_core).
		# Accept either spelling when checking whether the module exists.
		alt="$(printf '%s' "$name" | tr '_' '-')"
		alt2="$(printf '%s' "$name" | tr '-' '_')"
		if [ -e "$K/$name.ko" ] || [ -e "$K/$alt.ko" ] || [ -e "$K/$alt2.ko" ]; then
			printf '%s\n' "$line" >> "$tmp"
			kept=$((kept + 1))
		else
			changed=1
			dropped=$((dropped + 1))
		fi
	done < "$f"
	if [ "$changed" = 0 ]; then
		rm -f "$tmp"
	else
		if [ -s "$tmp" ]; then
			cat "$tmp" > "$f"
		else
			rm -f "$f"
		fi
		rm -f "$tmp"
	fi
done
# OpenWrt's kmod package metadata may leave /etc/modules-boot.d symlinks pointing
# at /etc/modules.d entries removed above. Drop dangling symlinks so kmodloader
# does not log "failed to open" on every boot.
boot_dropped=0
for l in /etc/modules-boot.d/*; do
	[ -L "$l" ] || continue
	if [ ! -e "$l" ]; then
		rm -f "$l"
		boot_dropped=$((boot_dropped + 1))
	fi
done
logger -t clean-modules-d "kept $kept module entries, dropped $dropped; removed $boot_dropped dangling modules-boot.d links"
echo "kept $kept dropped $dropped bootlinks_removed $boot_dropped"
