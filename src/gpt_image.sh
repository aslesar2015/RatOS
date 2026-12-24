#!/usr/bin/env bash
# GPT support for the image resize functions of CustomPiOS 1.5.0, and a fix for
# its package lookup.
#
# CustomPiOS deletes and recreates the partition with scripted fdisk input made
# for MBR, and cuts off the backup GPT when shrinking. build_dist appends this
# file to common.sh. Images with an MBR still use the original functions.

eval "$(declare -f enlarge_ext | sed '1s/enlarge_ext/enlarge_ext_mbr/')"
eval "$(declare -f shrink_ext | sed '1s/shrink_ext/shrink_ext_mbr/')"

function is_gpt_image() {
  [ "$(sfdisk --json "$1" | jq -r '.partitiontable.label')" == "gpt" ]
}

function gpt_partition_start() {
  sfdisk --json "$1" | jq ".partitiontable.partitions[] | select(.node == \"$1$2\").start"
}

# e2fsck returns 1 if it corrected something, which is fine
function gpt_check_ext() {
  e2fsck -fy "$1" || [ $? -eq 1 ]
}

function enlarge_ext() {
  # call like this: enlarge_ext /path/to/image partition size_in_mb
  if ! is_gpt_image "$1"; then
    enlarge_ext_mbr "$@"
    return
  fi
  local image=$1 partition=$2 size=$3 start lodev
  echo_green "Adding $size MB to GPT partition $partition of $image"
  start=$(gpt_partition_start "$image" "$partition")
  truncate --size="+${size}M" "$image"
  sfdisk --relocate gpt-bak-std "$image"
  echo ", +" | sfdisk --no-reread --no-tell-kernel -N "$partition" "$image"

  detach_all_loopback "$image"
  lodev=$(losetup -f --show -o $((start * 512)) "$image")
  gpt_check_ext "$lodev"
  resize2fs -p "$lodev"
  losetup -d "$lodev"
  trap - EXIT
}

function shrink_ext() {
  # call like this: shrink_ext /path/to/image partition size_in_mb
  if ! is_gpt_image "$1"; then
    shrink_ext_mbr "$@"
    return
  fi
  local image=$1 partition=$2 size=$3 start sectors lodev
  echo_green "Shrinking GPT partition $partition of $image to $size MB"
  start=$(gpt_partition_start "$image" "$partition")
  sectors=$((size * 2048))

  detach_all_loopback "$image"
  lodev=$(losetup -f --show -o $((start * 512)) "$image")
  gpt_check_ext "$lodev"
  resize2fs -p "$lodev" "${sectors}s"
  losetup -d "$lodev"

  # Changing the size in place keeps the partition's UUID, type and boot flag.
  echo "$start, $sectors" | sfdisk --no-reread --no-tell-kernel -N "$partition" "$image"
  # Move the backup GPT behind the partition, truncate, then move it to the end.
  sfdisk --relocate gpt-bak-mini "$image"
  truncate --size=$(((start + sectors + 2048) * 512)) "$image"
  sfdisk --relocate gpt-bak-std "$image"
  sfdisk --verify "$image"
  # minimize_ext leaves a trap for its loop device, which is detached by now
  trap - EXIT
}

# The original also reports packages that are only referred to by others, like
# policykit-1 in Debian 13, and the install fails.
function is_in_apt() {
  if apt-cache policy "$1" | grep -q "Candidate: [^(]" \
    || apt-get install --simulate --yes "$1" &> /dev/null; then
    echo 1
  else
    echo 0
  fi
}
