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
logger -t clean-modules-d "kept $kept module entries, dropped $dropped"
echo "kept $kept dropped $dropped"
