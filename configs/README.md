# Configs

Live configuration for fish, foot, starship, Helix, Noctalia and Hyprland.

Each entry below is the **real** directory/file. The path in `$HOME` is a
symlink pointing back here, so edits made by the app and edits made in this
repo are the same bytes — nothing to copy or sync.

| App | Real location (this repo) | Symlink in `$HOME` |
| --- | --- | --- |
| fish | `dotfiles/configs/fish/` | `~/.config/fish` |
| foot | `dotfiles/configs/foot/` | `~/.config/foot` |
| starship | `dotfiles/configs/starship/starship.toml` | `~/.config/starship.toml` |
| Helix | `dotfiles/helix_configs/` | `~/.config/helix` |
| Noctalia (declarative) | `dotfiles/configs/noctalia/` | `~/.config/noctalia` |
| Noctalia (GUI overrides) | `dotfiles/configs/noctalia/.state/settings.toml` | `~/.local/state/noctalia/settings.toml` |
| Noctalia (UI state) | `dotfiles/configs/noctalia/.state/state.toml` | `~/.local/state/noctalia/state.toml` |
| Hyprland | `dotfiles/configs/hypr/` | `~/.config/hypr` |

## Recreate the links

```sh
~/dotfiles/configs/link.sh
```

The script is idempotent. On the first run it moves a real config into this
repo. If the repo already has a copy, the live path is backed up as
`<path>.bak.<timestamp>` and then replaced with a symlink, so it is safe to run
again. Use `--dry-run` to preview and `--strict` to refuse replacing anything.

Run it after cloning the dotfiles on a new machine. The main installer calls it
automatically.

## Notes

- Noctalia writes `settings.toml` **through** the symlink, so GUI changes land
  directly in this repo (verified in the Noctalia docs).
- `settings.toml` / `state.toml` live in the `.state/` subfolder because
  Noctalia auto-loads every top-level `*.toml` in the config dir; keeping them
  nested avoids parsing `state.toml` as declarative config.
- `~/.config/noctalia/palettes/` is kept here too — custom palettes belong to
  the config layer.
- `settings.toml.bak.*` files, `community-*` catalogs and notification history
  stay in `~/.local/state/noctalia/`; they are app-managed/runtime data, not
  config, and are intentionally not tracked.
- `hypr/backup/` and `*.bak.*` files are included because they are part of the
  Hyprland config directory.
- Wallpaper/lockscreen/avatar paths in `configs/noctalia/` are absolute.
  `../scripts/25-set-noctalia-wallpaper.sh` rewrites them to the current
  machine's `~/dotfiles/wallpapers/...` path.
