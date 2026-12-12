# Patter: the scripting language of Stacks

Stacks is an original card-stack authoring tool for the Lisa Office System
(`apps/stacks/`). Every object in a stack (each button, field, card and
background, and the stack itself) can carry a script written in Patter.
A script is a list of handlers. Each handler answers a message.

```
on mouseUp
  repeat with i = 1 to 3
    doMenu "New Card"
    put "Page " & the number of cards into field 1
  end repeat
  visual effect wipe right
  go to card 1
  answer "Made " & the number of cards & " cards" with "Fine" or "Hmm"
  put it into msg
end mouseUp
```

## Messages and the message path

Stacks sends a message when something happens:

| Message | Sent to | When |
|---|---|---|
| `mouseDown`, `mouseUp` | the button, the locked field or the card clicked | a click while browsing (`mouseUp` only if the mouse is still inside) |
| `openField` | the field | typing starts in a field |
| `openCard`, `closeCard` | the card | going to and leaving a card |
| `openBackground`, `closeBackground` | the card | going to a card with a different background |
| `newCard`, `newBackground`, `deleteCard` | the card | Edit and Objects menu commands |

A message goes first to its target. If the target has no handler for it,
the message travels on: a button or field passes it to the card, the card
to its background, the background to the stack. `pass name` inside a
handler sends the message on along the same path after the handler has
run.

A statement that is not a built-in command, such as `greet "Ann"`, sends
the message `greet` with its arguments to the object whose script is
running (and so on along the path). `function name` handlers answer calls
like `name(1, 2)` in expressions; `return value` gives their result.

## Commands

- `put expr [into | after | before] container` (with no container, into
  the message box)
- `get expr` (into `it`)
- `set [the] property [of object] to expr`; `set the userLevel to n`
- `add expr to container`, `subtract expr from container`,
  `multiply container by expr`, `divide container by expr`
- `go [to] card n | next | prev | first | last | any | "name"`;
  `go back`
- `find expr` (searches fields from the card after the last find, and
  boxes the text found)
- `answer expr [with expr [or expr]]` (the button clicked goes into `it`)
- `beep [n]`, `play "c4q e g c5h"` (notes a to g with `#` and `b`, octave
  digits, `r` for a rest, `w h q e s` for whole to sixteenth notes),
  `wait n [seconds | ticks]`
- `show object`, `hide object`
- `visual effect wipe left | right | up | down`, `iris open | close`,
  `barn door open | close`, `dissolve`, `venetian blinds` (used by the
  next card change)
- `send "message" to object`, `push card`, `pop card`
- `doMenu "Next"` (and New Card, Delete Card, New Background,
  Background, Back, First, Prev, Last, Find, Message, New Button, New
  Field, Card Info, Stack Info, Clear Picture, Invert Picture)
- `choose browse | button | field | pencil | brush | eraser | line |
  rectangle | oval | bucket | spray tool`
- `global name, ...`, `exit name`, `exit repeat`, `next repeat`,
  `pass name`, `return expr`

## Control structures

```
if condition then statement
if condition then statement else statement
if condition then
  ...
else if condition then
  ...
else
  ...
end if

repeat [forever]           repeat n [times]
repeat while condition     repeat until condition
repeat with i = a to b     repeat with i = b down to a
end repeat
```

## Expressions

- Numbers, `"strings"`, variables (local to a handler unless declared
  `global`), and the special containers `it`, `msg` and `me`.
- Operators, lowest to highest: `or`; `and`; `= <> < > <= >=`,
  `is`, `is not`, `contains`, `is in`; `&` and `&&` (join, with a space);
  `+ -`; `* / div mod`; `^`; `not`, unary minus.
- Chunks: `char 3 of x`, `word 2 to 4 of field 1`, `item 2 of x`,
  `line 1 of field "Notes"`; `put "x" into word 3 of field 1` changes
  just that part.
- Functions: `random(n)`, `length(s)`, `abs`, `round`, `trunc`, `sqrt`,
  `max(...)`, `min(...)`, `average(...)`, `sum(...)`, `offset(a, b)`,
  `charToNum(c)`, `numToChar(n)`, `upper(s)`, `lower(s)`, and any
  `function` handler on the message path.
- `the` forms: `the number of cards | backgrounds | buttons | fields`,
  `the number of card buttons`, `the number of words in x`,
  `the length of x`, `the result`, `the target`, `the ticks`,
  `the seconds`, `the userLevel`, `the property of object`.

## Objects and properties

Objects are named as `button 2`, `card button "OK"`, `field 1`,
`card field id 7`, `background field "Name"`, `card 3`, `card "Index"`,
`this card`, `next card`, `this background`, `this stack`, `me` and
`the target`. A plain `field` is a background field and a plain
`button` a card button, unless the script says otherwise.

Properties: `name`, `number`, `visible`, `hilite`, `autoHilite`,
`showName`, `lockText`, `showLines`, `style`, `textSize`, and the
rectangle: `left`, `top`, `right`, `bottom`, `width`, `height`.

## The message box

Go > Message shows the message box over the foot of the card. Typing
with nowhere else to type opens it too. Return runs what it holds: a
command runs, a message is sent to the card, and an expression is
replaced by its value (`3 * 4 + 1` gives `13`).

## User levels

The Level menu sets what the user may do: Browsing (click buttons and
read), Typing (also type in fields and add cards), Painting (also the
paint tools and editing the background), Authoring (also the button and
field tools and the Objects menu), Scripting (also editing scripts).
