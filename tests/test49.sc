newsheet "ONE"
newsheet "TWO"
movetosheet "TWO"
let A0 = {"ONE"}!A0+1
let A1 = A2+1
let A2 = {"ONE"}!B0+1
let B0 = 5
movetosheet "ONE"
let A0 = A1+1
let A1 = A2+1
let A2 = A3+1
let A3 = {"TWO"}!B0
let B0 = {"TWO"}!A0+A3
let B1 = B0+1
let B2 = @sum(A0:B1)+C5
let C0 = @sum(C1:C5)
let C1 = C2+C3
let C2 = C3+C4
let C3 = C4+C5
let C4 = C5*2
let C5 = 1
leftstring D0 = @substr(D1,1,3)
leftstring D1 = D2#"x"
leftstring D2 = @fmt("%.0f",A0)
goto A0
