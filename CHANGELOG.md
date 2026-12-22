# Changelog

## 0.2.0 - Unreleased

- Replace the fading trail with a Neovide-style smear: four corners, each on a
  critically damped spring.
- Redirect a running animation when the cursor moves again.
- Draw with anti-aliased coverage, including blank space past line ends.
- Add `cursor-comet-trail-size` and `cursor-comet-ignored-modes`.
- Skip terminal buffers (ghostel, vterm, eat, term).
- Rename `cursor-comet-duration` to `cursor-comet-animation-length`. The old
  name still works but is obsolete.
- Run the animation at 60 frames per second by default.

## 0.1.0 - 2026-08-28

- Add configurable tapered cursor trails.
- Animate frame-wide movement across ordinary windows and minibuffer.
- Support cursor-color inheritance, duration, distance, and fade interval.
- Add Doom Emacs, package-vc, and manual installation instructions.
