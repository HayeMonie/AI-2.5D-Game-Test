extends RefCounted
## Sources are the current AssetsPreview Fixtures instances, not GLB names.
## Rows: node, title, pool, form, face yaw(s) relative to the fixture, optional zone.
const SITES := {
	"CC01": [["P03_1","工具柜","parts","drawer",[0,90]],["P01_1","值班桌","personal","drawer",[0,90]]],
	"GAS01": [["P04_1","饮料冷柜","drink","cooler",[0]],["P03_1","收银机钱箱","cash","drawer",[-180]],["P05_1","车用备品格柜","parts","shelf",[0]]],
	"SHOP02": [["P01_1","零件抽屉柜","parts","drawer",[0]],["P10_1","短料栏","parts","shelf",[90]],["P06_1","样件翻斗岛","parts","island",[0,180]]],
	"SHOP03": [["P04_1","分类药柜","medical","drawer",[0]],["P05_1","遮光储物柜","medical","drawer",[0]],["P08_1","非处方药架","medical","island",[0,180]]],
	"SHOP04": [["P01_1","布卷架","textile","shelf",[0]],["P07_1","散卷篮架","textile","shelf",[0,180,90]],["P10_1","领件浅层架","textile","shelf",[0,180]]],
	"TENT01": [["P02_1","口粮周转箱","food","bag",[0,90,-90]],["P04_1","后勤帆布包","personal","bag",[0,90,-90]],["P06_1","封存配给箱","drink","drawer",[90]]],
	"DINER01": [["P02_1","点单台钱匣","cash","drawer",[180],"R02"],["P06_1","干货柜","food","drawer",[0]],["P07_1","食材冷藏柜","drink","cooler",[180,0]]],
	"WASH01": [["P03_1","耗材矮柜","clean","drawer",[0,180]],["P04_1","备件工具柜","parts","drawer",[0]]],
	"GUARD01": [["P01_1","值班抽屉桌","personal","drawer",[180,90,0]],["P05_1","雨具窄柜","textile","drawer",[0,90]]],
	"GARAGE01": [["P04_1","后室窄料架","parts","shelf",[0]],["P02_1","维修工具车","parts","drawer",[0,180,90],"C03"]],
	"WARE01": [["P02_1","开放周转箱","parts","shelf",[0,180,90,-90]],["P05_1","后墙周转货架","parts","shelf",[0]],["P10_1","待封订单箱","parts","drawer",[0,180,90,-90]]],
	"MOTEL01": [["P07_1","前台寄存箱","personal","bag",[0,180,90,-90]],["P02_1","101 房旅行包","personal","bag",[180,90,-90]],["P02_2","102 房旅行包","personal","bag",[180,90,-90]],["P02_3","103 房旅行包","personal","bag",[180,90,-90]]],
	"KIOSK01": [["P02_1","零钱匣","cash","drawer",[180]],["P06_1","侧端薄刊箱","clean","bag",[0,90,-90]]],
	"POWER01": [["P02_1","备品翻盖箱","electric","drawer",[0,180,90,-90]],["P05_1","巡检写字台","electric","drawer",[0,180]]],
	"CLINIC01": [["P03_1","分类药品柜","medical","drawer",[0]],["P05_1","处置器械推车","medical","shelf",[0,180,90,-90]]],
	"HOUSE01": [["P09_1","茶几抽屉","personal","drawer",[0,180,90,-90]],["P03_1","厨房矮柜","food","drawer",[0]],["P14_1","双格冰箱","drink","cooler",[0,90,180]],["P05_1","床边衣箱","textile","bag",[0,180,90,-90]]],
	"ROW01": [["P03_1","左户针线盒","textile","drawer",[0,180,90,-90]],["P04_1","中户面包箱","food","drawer",[0,180,90,-90]],["P05_1","右户维修包","parts","bag",[0,180,90,-90]]],
	"FIRE01": [["P01_2","消防个人柜","personal","drawer",[0]],["P10_1","救援补给筐","medical","shelf",[0]],["P06_1","值班书桌","personal","drawer",[0]]],
	"PUMP01": [["P03_1","防潮备品柜","parts","drawer",[0]],["P09_1","巡检防水盒","electric","drawer",[0,180,90,-90]]],
	"GREEN01": [["P09_1","配土备用袋","garden","bag",[0,180,90,-90]],["P10_1","分苗手提筐","garden","shelf",[0,180,90,-90]]],
	"WC01": [["P03_1","清扫用品柜","clean","drawer",[0]]],
}

# Points min/max, stacks min/max, required pool if any. An actual point holds at most two stacks.
const BUDGETS := {
	"HOUSE01": [1,2,2,4], "MOTEL01": [2,3,3,5], "ROW01": [1,2,2,4],
	"SHOP02": [2,3,3,6,"parts"], "SHOP03": [2,3,3,5,"medical"], "SHOP04": [2,3,3,5,"textile"],
	"CLINIC01": [1,2,2,4,"medical"], "WARE01": [2,3,3,6,"parts"], "FIRE01": [2,2,3,4,"medical"],
	"DINER01": [2,3,3,5,"food"], "TENT01": [2,2,3,4,"food"], "GAS01": [2,3,3,5,"drink"],
	"WC01": [0,1,0,1],
}

# Per-pool weights. Quantity per stack is one, except the existing cash stack.
const POOLS := {
	"food": [["food_biscuit",5],["food_bean_can",4],["food_chocalate",2]],
	"drink": [["drink_water",6],["food_soda",3]],
	"personal": [["food_biscuit",4],["drink_water",4],["mat_cloth",3],["cash",1]],
	"medical": [["med_bandage",5],["med_aspirin",3],["med_splint",2]],
	"parts": [["mat_bolt",6],["mat_duct_tape",4],["mat_nail",3],["mat_electric",1]],
	"textile": [["mat_cloth",6],["mat_rope",2],["mat_scissors",1]],
	"electric": [["mat_battery_r6",5],["mat_electric",4],["mat_duct_tape",2]],
	"clean": [["mat_cloth",5],["mat_duct_tape",2],["mat_rope",2]],
	"cash": [["cash",1]],
	"garden": [["mat_seed_carrot",5],["mat_seed_cabbage",4],["mat_rope",2]],
}
