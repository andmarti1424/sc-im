newsheet "ONE"
newsheet "TWO"
movetosheet "TWO"
let A0 = @sum({"ONE"}!A0:{"ONE"}!A3)
let A1 = A0*2
movetosheet "ONE"
let A0 = 1
let A1 = 2
let A2 = 3
let A3 = 4
let B0 = A0*2
let B1 = 0
let B2 = 0
let B3 = 0
let C0 = @sum(A0:A3)
let C1 = C0+{"TWO"}!A1
let C2 = @max(A0:B3)
goto B0
