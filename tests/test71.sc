newsheet "ONE"
movetosheet "ONE"
let A0 = 1
let A1 = 2
let A2 = 3
let B0 = A0+A1
let B1 = B0+A2
let B2 = @sum(A0:B1)
let C0 = B1+B1
let C1 = B0+C0
let C2 = C0+C1+B2
newsheet "Two"
movetosheet "Two"
let A0 = 100
movetosheet "ONE"
