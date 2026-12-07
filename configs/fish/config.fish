if status is-interactive
    # No greeting / starter message
    set -g fish_greeting
    starship init fish | source
    # eza: ls with icons
    alias ls='eza --icons --group-directories-first'
    alias ll='eza -l --icons --group-directories-first --git'
    alias la='eza -la --icons --group-directories-first --git'
    alias lt='eza --tree --icons --level=2'

    # bat as cat
    alias cat='bat'

    alias hx='helix'

    # zoxide: smarter cd (replaces cd, normal paths still work)
    if type -q zoxide
        zoxide init fish --cmd cd | source
    end

    # fzf: Ctrl-R history, Ctrl-T files, Alt-C dir jump
    if type -q fzf
        fzf --fish | source
    end
end


# Added by Antigravity CLI installer
set -gx PATH "/home/srikanth/.local/bin" $PATH
