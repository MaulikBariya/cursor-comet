# cursor-comet

Neovide-style animated cursor smear for graphical Emacs 29.1+, with no dependencies.

`cursor-comet-mode` treats the cursor as a shape with four corners, each on its
own spring. Corners facing the direction of travel arrive first and the others
lag, so the cursor stretches into a smear and then settles. Moving again
mid-animation redirects the smear from where it is, so held keys give one
continuous motion.

It works across windows and the minibuffer. Movements shorter than
`cursor-comet-minimum-distance` don't start an animation.

## Install

### Emacs 29 package-vc

```elisp
(package-vc-install "https://github.com/MaulikBariya/cursor-comet")
(require 'cursor-comet)
(cursor-comet-mode 1)
```

### Doom Emacs

Add to `$DOOMDIR/packages.el`:

```elisp
(package! cursor-comet
  :recipe (:host github :repo "MaulikBariya/cursor-comet"))
```

Add to `$DOOMDIR/config.el`:

```elisp
(use-package! cursor-comet
  :config
  (setq cursor-comet-minimum-distance 2)
  (cursor-comet-mode 1))
```

Run `doom sync`, then restart Doom Emacs.

### Manual

```sh
git clone https://github.com/MaulikBariya/cursor-comet.git
```

```elisp
(add-to-list 'load-path "/path/to/cursor-comet")
(require 'cursor-comet)
(cursor-comet-mode 1)
```

## Configure

```elisp
(setq cursor-comet-minimum-distance 2    ; in character cells
      cursor-comet-animation-length 0.15 ; seconds until the trailing corners arrive
      cursor-comet-trail-size 0.8        ; 0 moves a rigid block, 1 is the longest smear
      cursor-comet-color nil)            ; nil follows cursor color
```

Run `M-x customize-group RET cursor-comet` for all options. Toggle with
`M-x cursor-comet-mode`.

The smear is skipped in the terminal modes listed in
`cursor-comet-ignored-modes`: ghostel, vterm, eat and term.

### Upgrading from 0.1.0

`cursor-comet-duration` is now `cursor-comet-animation-length`. The old name
still works but is obsolete.

## Compatibility

- Requires graphical Emacs 29.1 or newer.
- Uses standard Emacs overlays and pixel-coordinate APIs; no native module.
- Designed for X11 and PGTK/Wayland Linux builds.
- Terminal Emacs and every theme/font/scaling combination are not guaranteed.
- Mode lines, fringes, and other window decorations are intentionally skipped.


## Contributing

Bug reports should include Emacs version, `window-system`, Linux distribution,
desktop environment, and whether session uses X11 or Wayland.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
