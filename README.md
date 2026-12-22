# Caelestia-like Dot Files for Omarchy

Hyprland, Omarchy shell plugins, terminals and helper scripts.
The layout mirrors `$HOME`; `links.txt` lists what gets linked.

## Install

    git clone https://github.com/hfzdzakii/Caelestia-like-Dot-Files-Omarchy.git ~/dotfiles
    ~/dotfiles/dotsync install
    ln -s ~/dotfiles/dotsync ~/.local/bin/dotsync

Existing files are moved to `~/dotfiles-backup-<time>` first.
`monitors.lua`, `input.lua` and the lid/sleep scripts are specific to this laptop: check them before using them elsewhere.

Not included: `matugen` (install it separately) and wallpapers in `~/Wallpapers`.

## Update

    dotsync                      # commit and push all changes
    dotsync "change bar colors"  # with a message
    dotsync add ~/.config/foo    # track something new
