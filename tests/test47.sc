set default_copy_to_clipboard_cmd="cat <"
let A0 = 5
label A0 = "center"
let B0 = 5
leftstring B0 = "left"
let C0 = 1
rightstring D0 = "text"
let A1 = "a"+1
let B1 = -3
rightstring B1 = "right"
leftstring C1 = "a text that is longer than the column"
let A2 = 1
fmt A2 "d%Y"
let B2 = 0
leftstring B2 = "zero"
let C2 = 1234.5
fmt C2 "#,###.00"
leftstring C2 = "comma"
goto A0
