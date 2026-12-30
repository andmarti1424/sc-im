newsheet "main"
newsheet "data 1"
movetosheet "data 1"
let A0 = 10
let B0 = 20
let B1 = B0+1
leftstring A1 = "hi"
let C0 = 1/0
movetosheet "main"
let A0 = @nval("data 1","B",0)
let A1 = @nval("data 1","B",@myrow)*2
leftstring A2 = "data 1"
let A3 = @nval(A2,"A",0)
let A4 = @nval("A",3)
let A5 = @nval("none","A",0)
let A6 = @nval("main","A",3)+1
let A7 = @nval("data 1","A",1)
let A8 = @nval("data 1","ZZZ",1)
leftstring B0 = @sval("data 1","A",1)
leftstring B1 = @sval("data 1",@coltoa(0),1)#"!"
leftstring B2 = @sval("B",0)
leftstring B3 = @sval(A2,"A",1)
leftstring B4 = @sval("none","A",1)
leftstring B5 = @sval("main","B",0)
goto A0
