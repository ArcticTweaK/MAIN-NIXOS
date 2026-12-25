# The engine patch

`glide.patch` changes KDE's KTextEditor for this editor only; Kate is untouched.
The caret slides to its new place and scrolling runs out softly, at the refresh
rate of the screen. The text is always at its final place at once; only the
painting follows for about a tenth of a second.

It outlines the block around the caret, in the colour of its nesting level, and
always paints whole rows: the engine draws the selection of wrapped lines wrongly
in anything narrower.

Brackets get a colour per nesting level, the headers of the blocks you are in stay
at the top while scrolling, and only the line where the debugger stands is tinted.
Never call `setFormats()` on a layout that is finished: it throws its lines away and
the next painting crashes. That is why changed bracket colours are drawn over it.

It also removes the hatching beside wrapped lines.

If a KDE update makes the patch fail, the build stops and the running system is
not touched. Remove the `patches` line in `../default.nix` to build without the
gliding until the patch is adapted. The two speeds are the numbers in
`glideStep()`: 38 for scrolling, 24 for the caret, in milliseconds.
