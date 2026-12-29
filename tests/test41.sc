newsheet "ONE"
newsheet "TWO"
movetosheet "TWO"
let A0 = 100
let B0 = {"ONE"}!A0+A0
let B1 = @sum({"ONE"}!A0:{"ONE"}!A5)
movetosheet "ONE"
let A0 = 1
let A1 = 2
let A2 = 3
let A3 = 4
let A4 = 5
let A5 = 6
let B0 = A0*10
let B1 = A1+B0
let B2 = A2+B1
let B3 = A3+B2
let B4 = A4+B3
let B5 = A5+B4
let C0 = @sum(A0:B5)
let C1 = C0+{"TWO"}!A0
goto A0
