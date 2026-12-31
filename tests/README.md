# Plays

A play is a list of clicks and keys for CADZ, with checks in between. The first line says what it is about.
From the CADZ folder:

    build/cadz --play tests/block.play
    for p in tests/*.play; do build/cadz --play $p || echo "$p FAILED"; done

A play that fails names its line, and leaves a picture of the window in `failed.ppm`. Files that plays save go to
`build/plays/`. No window opens.

## Doing

| | |
|---|---|
| `size 1280 800` | the size of the window |
| `open FILE`, `add FILE`, `save FILE`, `export FILE` | files; `start FILE` stops at the questions about units |
| `press Fillet` | click a button or a word on the screen |
| `put Radius = 5` | fill in a field of the panel |
| `key ctrl+z`, `type 12` | the keyboard |
| `run shell` | a command from the menus, by its name in `src/bar.zig` |
| `sketch circle` | a sketch tool, by its name in `src/sketcher.zig` |
| `at 20 15 20` | click the point X Y Z of the model; with `add`, as if Ctrl is down |
| `hover 20 15 20` | move the pointer there |
| `click 300 250`, `double`, `move` | the same by window position |
| `drag left 40 -8` | drag from where the pointer is; with `zoom`, the wheel turns halfway |
| `row 2`, `row2 2`, `eye 2`, `fold 2` | in the tree, from 0: click, double click, hide, fold |
| `chip 2`, `chip2 2` | a step in the history at the bottom, from 0: click, double click |

## Checking

| | |
|---|---|
| `says Through all`, `silent Units` | these words are, or are not, on the screen |
| `volume 24000`, `total 48000` | the volume of the open part, of all parts (mm³) |
| `corner 86 30 20` | the highest X, Y, and Z of all parts |
| `middle 65 5 5` | the middle of what is chosen |
| `mark`, `gained 5 200` | the volume grew by something from 5 to 200 since `mark` |
| `shown`, `blank` | something, or nothing, of the parts is on the screen |
| `spot 0 0 0`, `stays` | a point of the model is where it was on the screen since `spot` |
| `arrows centered`, `arrows aside` | the arrows are in the middle of what is chosen, or on the part of it that is seen |
| `sound` | no step has a problem |
| `features 3`, `bodies 2` | steps and bodies in the open part |
| `items 4`, `parts 3`, `groups 1`, `joints 1` | placed parts, different parts, groups, joints |
| `shapes 4`, `ties 9`, `free 2` | in a sketch: shapes, rules, and ways left to move |
| `chosen 1`, `rows 5`, `mode sketch`, `unsaved 1` | the state of the window |

`shot FILE.ppm` saves a picture of the window. The other words are in `src/play.zig`.

## Files

`bracket.step`, `robot.step`, and `bends.cadz` were made in CADZ for these plays. `old.cadz` is in the first file format.
