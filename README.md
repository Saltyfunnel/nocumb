# umbriel-noctalia

Minimal Arch -> Umbriel compositor + Noctalia v5 shell.

```
git clone <this repo> && cd umbriel-noctalia
chmod +x install.sh
./install.sh
```

## Layout

- `install.sh`: installs packages, copies configs, enables services
- `packages/*.txt`: one package per line (`#` for comments)
- `config/`: copied to `~/.config/` (umbriel, fish, environment.d)
- `system/greetd/config.toml`: copied to `/etc/greetd/` when `GREETER=1`

## Options

| Variable | Effect |
| --- | --- |
| `REVIEW=1` | let yay prompt instead of `--noconfirm` |
| `GPU=amd\|nvidia\|intel\|none` | override GPU detection |
| `FORCE_CONFIG=1` | back up existing configs to `.bak` and overwrite |
| `GREETER=1` | install and enable greetd + cage greeter |

Existing configs are never overwritten unless `FORCE_CONFIG=1`.

## Starting Umbriel

Default: log in on a TTY and run `umbriel`. To autostart on tty1, uncomment
the block at the bottom of `config/fish/config.fish`.

## Greeter troubleshooting

If the greeter shows only GPU errors and no prompt:

- NVIDIA: add `nvidia_drm.modeset=1 nvidia_drm.fbdev=1` to the kernel command line
- VM: use the `WLR_RENDERER=pixman` command in `system/greetd/config.toml`
- Logs: `journalctl -b -u greetd --no-pager`
- Disable: `sudo systemctl disable greetd`
