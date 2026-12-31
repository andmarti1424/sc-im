# colors of a sheet
redefine_color "RED" 250 10 20
DEFINE_COLOR "sky" 75 50 200
define_color "sand" 200 180 90
newsheet "ONE"
newsheet "Two"
movetosheet "ONE"
let A0 = 5
cellcolor A0 "fg=sky bg=sand"
color "type=NUMB fg=RED bg=DEFAULT_COLOR bold=1 dim=0"
movetosheet "Two"
let B1 = 7
COLOR "type=HEADINGS fg=sky bg=WHITE"
color "type=NUMB fg=GREEN bg=BLACK"
