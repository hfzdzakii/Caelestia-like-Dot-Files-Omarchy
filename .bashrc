# Omarchy environment (OMARCHY_PATH + PATH), needed even for non-interactive shells
[[ -r /usr/share/omarchy/default/bash/env-bootstrap ]] && source /usr/share/omarchy/default/bash/env-bootstrap

# If not running interactively, don't do anything else (leave this above the rc source)
[[ $- != *i* ]] && return

# All the default Omarchy aliases and functions
# (don't mess with these directly, just overwrite them here!)
source "$OMARCHY_PATH/default/bash/rc"

# Add your own exports, aliases, and functions here.
#
# Make an alias for invoking commands you use constantly
# alias p='python'

# Ensure Steam launches with 1x GDK_SCALE, proportional UI scaling, and NVIDIA PRIME offload.
steam() {
  if [[ " $* " == *" -shutdown "* ]]; then
    command steam "$@"
  else
    GDK_SCALE=1 \
      __NV_PRIME_RENDER_OFFLOAD=1 \
      __VK_LAYER_NV_optimus=NVIDIA_only \
      __GLX_VENDOR_LIBRARY_NAME=nvidia \
      command steam -forcedesktopscaling 1.25 "$@"
  fi
}
