# The engine patch

`glide.patch` changes KDE's KTextEditor for this editor only; Kate is untouched.
The caret slides to its new place and scrolling runs out softly, at the refresh
rate of the screen. The text is always at its final place at once; only the
painting follows for about a tenth of a second.

It outlines the block around the caret, in the colour of its nesting level, and
always paints whole rows: the engine draws the selection of wrapped lines wrongly
in anything narrower.

It also removes the hatching beside wrapped lines.

If a KDE update makes the patch fail, the build stops and the running system is
not touched. Remove the `patches` line in `../default.nix` to build without the
gliding until the patch is adapted. The two speeds are the numbers in
`glideStep()`: 38 for scrolling, 24 for the caret, in milliseconds.
