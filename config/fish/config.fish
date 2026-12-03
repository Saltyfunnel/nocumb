if status is-interactive
    starship init fish | source
    zoxide init fish | source
    direnv hook fish | source
    alias ls 'eza --icons'
end

# Optional: start Umbriel automatically when logging in on tty1 (no greeter).
# Uncomment to enable.
# if status is-login; and test -z "$WAYLAND_DISPLAY"; and test (tty) = /dev/tty1
#     exec umbriel
# end
