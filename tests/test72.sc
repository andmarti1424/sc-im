newsheet "ONE"
movetosheet "ONE"
let A0 = 5
let B0 = A0*2
label A1 = "center"
leftstring B1 = "a \"b\" & <c>"
rightstring A3 = "ñandú"
let C3 = -1.5
newsheet "Two"
movetosheet "Two"
let B1 = {"ONE"}!B0+1
newsheet "Empty"
movetosheet "ONE"
goto A0
