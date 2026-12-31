newsheet "Sheet1"
newsheet "Two"
movetosheet "Two"
let A0 = 7
let B0 = 7
let C0 = 7
let A1 = 7
let B1 = 7
let C1 = 7
goto A0
movetosheet "Sheet1"
let A0 = 1
let C0 = 3
let B1 = 5
let E0 = 9
let F0 = 9
let G0 = 9
let E1 = A0*9
let F1 = 9
leftstring G1 = "old"
let E2 = 9
let F2 = 9
let G2 = 1/0
fmt F0 "0.000"
fmt F2 "0.0"
let I0 = @sum(E0:F2)
let I1 = E1+1
goto E0
