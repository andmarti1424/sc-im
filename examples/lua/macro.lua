-- Example of a script for @lua. See README in this directory: it has to be copied before test.sc is opened
-- Columns and rows are numbers, and the first one is 0: A0 is 0,0 and C5 is 2,5

tmp = sc.lquery("Info from Lua, type a text: ")

sc.lsetstr(1, 1, "String from Lua")      -- write a text to B1

for a = 10, 20 do
    for b = 10, 20 do
        sc.lsetnum(a, b, (a-9) * (b-9))  -- write some numbers, from K10 to U20
    end
end

sc.lsetform(1, 5, "@sum(a6:a8)")         -- write a formula to B5

sc.lsetnum(1, 4, sc.maxcols())           -- write the current number of columns to B4

c, r = sc.a2colrow("c5")                 -- the column and the row of C5, as numbers: 2 and 5
sc.lsetstr(1, 2, sc.colrow2a(c, r) .. " is column " .. c .. " and row " .. r)  -- and the other way, to B2

sc.sc("LET C22=B5*5")                    -- send a command to sc-im

-- do not use print() here: it writes over the screen

return tmp                               -- the text that the user entered is shown in the cell that has @lua
