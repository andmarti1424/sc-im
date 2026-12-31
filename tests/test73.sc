# formulas that use other sheets. test73.sh exports them to xlsx
newsheet "ONE"
newsheet "My sheet"
newsheet "it's"
newsheet "2020"
newsheet "AB12"
newsheet "a-b"
newsheet "RC"
newsheet "Año"
newsheet "Two"
newsheet "Last"
movetosheet "ONE"
let A0 = 5
let A1 = 10
let A2 = 20
let B0 = {"Last"}!A0+1
movetosheet "My sheet"
let B1 = 7
movetosheet "it's"
let A0 = 30
movetosheet "2020"
let A0 = 40
movetosheet "AB12"
let A0 = 50
movetosheet "a-b"
let A0 = 60
movetosheet "RC"
let A0 = 70
movetosheet "Año"
let A0 = 80
movetosheet "Two"
let A0 = {"ONE"}!A0+1
let A1 = {"My sheet"}!B1*2
let A2 = {"it's"}!A0
let A3 = {"2020"}!A0
let A4 = {"AB12"}!A0
let A5 = {"a-b"}!A0
let A6 = {"RC"}!A0
let A7 = {"Año"}!A0
let A8 = {"ONE"}!$A$1+{"ONE"}!$A2+{"ONE"}!A$0
let A9 = @sum({"ONE"}!A0:A2)
let A10 = @max({"My sheet"}!A0:C5)+{"ONE"}!A0
let A11 = {"Last"}!A0*2
let B0 = A0+{"ONE"}!A0
let B1 = {"Two"}!A0*2
let B2 = @sum(A0:A1)
let B3 = $A$0-A1
movetosheet "Last"
let A0 = 3
