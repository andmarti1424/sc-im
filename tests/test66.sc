newsheet "Sheet1"
newsheet "Two"
movetosheet "Two"
let A0 = {"Sheet1"}!A0*100
goto A0
movetosheet "Sheet1"
let A0 = 3
let A1 = 4
let C0 = A0*2
let D0 = C0+1
leftstring E0 = "v"#@fmt("%.0f",A0)
leftstring A5 = "12"
leftstring A6 = "abc"
rightstring A7 = " 1 000 "
leftstring A8 = "-1.5e2"
leftstring A9 = "12 apples"
leftstring A10 = "D0"
let B5 = @slen(A5)
let G0 = 1/0
let G1 = 2
goto A0
