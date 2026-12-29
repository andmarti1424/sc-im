newsheet "ONE"
movetosheet "ONE"
let A1 = @dts(B1,C1,1)
let B1 = 2024
let C1 = 11
let A2 = @dts(B2,C2,1)
let B2 = @year(A1+31*86400)
let C2 = @month(A1+31*86400)
let A3 = @dts(B3,C3,1)
let B3 = @year(A2+31*86400)
let C3 = @month(A2+31*86400)
let A4 = @dts(B4,C4,1)
let B4 = @year(A3+31*86400)
let C4 = @month(A3+31*86400)
goto C1
