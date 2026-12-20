# 装备视觉与射击反馈规格（待实现）

记录用户提供的两张装备参考图设定，作为后续「用像素块拼凑装备形状」与「射击反馈」的实现依据。

## 图 1：直升机/炮塔下挂重型单管机炮（链炮）

### 视觉与结构描述（喂给 AI 的设定文本）

- 主体：一门挂载在大型军绿色炮塔/机体下方的重型单管自动机炮，带外露机械结构与巨型供弹链。
- 上部挂载：橄榄绿（军绿）涂装的厚重弧形装甲底座，边缘有铆钉与接缝，底部连接旋转轴环。
- 机炮主体：深枪灰色/哑光黑金属机匣，结构紧凑复杂，包含圆柱形电机/液压缸、管路、螺栓。
- 枪管与缓冲：左侧伸出一根细长黑色金属枪管，带制退器/消焰器；机匣后方有一根粗大的银灰色螺旋复进弹簧（缓冲器），垂直于机匣。
- 供弹系统：右上方是一段巨大的弧形金属弹链，由密集的银灰色弹链节和深色炮弹组成，从上方弯曲接入机匣右侧。
- 光影与材质：写实硬表面军工风（Hard-surface military），金属磨损、哑光烤漆、油渍与厚重感；户外自然漫射光。

### AI 绘画提示词（Prompt）

中文：

> 写实军事硬表面概念设计，一门重型单管自动机炮悬挂在军绿色装甲炮塔下方，黑色枪灰色复杂机械机匣，细长黑色枪管，粗大的螺旋缓冲弹簧，右侧连接巨大的弧形金属弹链与炮弹，液压管线与电机外露，橄榄绿与哑光黑配色，高细节机械结构，军工写实风格，白底/纯色背景，3D游戏资产参考，8K，正交视角或侧面特写。

英文（MJ/SD）：

> Realistic military hard-surface weapon design, heavy single-barrel autocannon mounted under an olive drab armored turret, matte gunmetal grey complex receiver, long black barrel, large helical recoil spring, massive curved ammunition feed chute with linked shells on the right, exposed hydraulic cylinders, cables and motors, olive green and matte black palette, gritty metallic texture, game asset reference, isolated on clean background, studio lighting, 8k, highly detailed mechanical parts.

## 图 2：多管转管机炮（加特林式）与 U 型弹链

### 视觉与结构描述

- 主体：一门六管旋转机炮（加特林机炮），安装在白色金属测试支架上。
- 枪管组：右侧伸出多根（6 根）平行排列的黑色金属枪管，由枪口箍和中部固定环束缚，呈圆柱形集束。
- 机匣与后座：左侧为深灰色方形/多边形厚重机匣，布满黑色电线、液压软管、黄绿色接头、金属支架与伺服电机。
- 供弹系统（视觉焦点）：一条极粗的 U 型弯曲金属弹链，装满黄铜/银灰色炮弹，由镂空金属链节固定，从机匣下方垂落弯曲并向上接入供弹口，机械感极强。
- 环境/支架：白色工业金属框架底座；背景为户外水泥地、金属围栏（游戏生成时可去掉背景）。

### AI 绘画提示词（Prompt）

中文：

> 写实军工3D游戏模型，六管转管加特林机炮，多根黑色平行枪管带固定箍，深灰色重型方形机匣，外露复杂液压软管、电线与黄绿色接口，标志性的U型弯曲金属供弹弹链，密集排列的炮弹与镂空链节，工业机械感，硬表面高精度建模，哑光黑与银灰金属材质，纯色背景，侧面全景展示。

英文：

> Realistic 3D game asset, six-barrel rotary Gatling autocannon, cluster of parallel black barrels with barrel clamps, heavy dark grey boxy receiver, exposed hydraulic hoses, wiring, yellow-green connectors, prominent U-shaped curved ammunition feed belt with densely packed shells and metallic links, industrial hard-surface design, matte black and steel textures, isolated on plain background, side view, ultra-detailed, 8k render.

## 实现状态（已实现）

- **像素块拼装**：已在 `src/mech/mech_visual.gd` 用 Godot 基础几何体（BoxMesh / CylinderMesh）拼装，不依赖外部贴图。
- **图 1 单管链炮**（重炮 `cannon` 武器类型）：军绿弧形装甲底座 + 铆钉 + 枪灰机匣 + 电机/液压管 + 细长黑色枪管与制退器 + 后方银灰螺旋复进弹簧 + 右上弧形金属弹链（黄铜炮弹/银灰链节）。实现于 `_build_chaincannon`。
- **图 2 六管加特林**（自动机炮 `autocannon` 武器类型）：深灰方形机匣 + 外露线缆与黄绿接头 + 6 根平行黑色枪管集束 + 枪口箍/固定环 + U 型弯曲弹链。实现于 `_build_gatling`。
- **射击反馈**（`src/mech/mech_effects.gd` + `Mech.resolve_shot`）：
  1. 子弹弹道：从枪口到命中点/最大射程的发光曳光（`tracer`，快速淡出）；
  2. 命中反馈：命中火花碎片（`impact`，重炮/溅射更大更亮），并经 `hit_confirmed` 中继给客户端 HUD；
  3. 环境反馈：枪口火光（OmniLight3D + 发光块），命中地形触发地形破坏，命中特效广播给所有端。
- 枪口位置由武器上的 `*Muzzle` 标记节点提供，供特效取起点。

## 待办（后续）

- **机甲内战斗机风格 HUD + 自瞄**：已在 `src/mech/cockpit_hud.gd` + `cockpit_hud_panel.gd` 实现，见下方记录。

## 机甲内座舱 HUD（已实现，写实军用航电版）

- **挂载**：`CockpitHud`（CanvasLayer）挂在机甲 `CockpitCamera` 下，随视角移动；内部 `CockpitHudPanel`（全屏 Control）用**军用航电绿**细线绘制，带轻微辉光与玻璃反光。仅本地拥有者且激活的机甲显示。
- **风格**（按用户确认）：绿色 HUD 符号投射在座舱平显玻璃上；航向刻度、俯仰梯、速度/高度、武器状态、锁定框；细线条、微发光、真实军用航电质感；UI 随玻璃轻微反光，非科幻全息。
- **元素**：
  - **航向刻度带**（顶部）：±45° 刻度，每 10° 标注，N/E/S/W 方位字母，中心三角 + `HDG xxx`。
  - **俯仰梯**（中心）：-30°..+30° 刻度，地平线更亮，随相机俯仰移动。
  - **速度 / 高度**：左侧 `SPD`（M/S）、右侧 `ALT`（M）。
  - **武器状态**：左下 `L ...`、右下 `R ...`（名称 / 弹药 / 装填，装填时转琥珀色）。
  - **燃料**：底部中央燃料条与 `FUEL x / y`。
  - **锁定框**：自瞄锁定目标四角括号 + 连线 + `LOCK` 与距离（绿色高亮，不再用橙色）。
  - **任务信息**：左上 `WAVE n/total 状态`、`ENEMY n`，右上 `TIME mm:ss`（从 Game 信号与 HUD 同源）。
  - **通知 / 结算横幅**：带暗带的绿色通知与大字横幅（任务完成/失败、机体损毁）。
- **旧 HUD 协调**：座舱 HUD 激活时，旧 2D HUD 隐藏其常驻面板、提示、通知与准星（保留暂停层、命中/受击反馈），避免与新 HUD 重叠；机甲释放后恢复。
- **自瞄触发**：按一下 `aim_lock`（Q）**切换**自瞄开/关（不再按住），开启时准星旁显示 `AIM ON`；候选为相机前方 ±60° 锥内（含屏幕外一圈），仍按「靠近屏幕中心优先」选敌，锁定框坐标夹在屏幕内。
- **自动换弹**：弹匣打空（ammo=0）且未在装填时自动开始装填（`Mech.tick_weapon`），HUD 状态随之显示「装填」。
- **输入**：`project.godot` 新增 `aim_lock`（Q）。
- **验证**：真实窗口冒烟 16/16 + 高达展示脚本 12/12（HUD 挂载可见、面板对齐、按 Q 切换自瞄、W/S 移动正常、第一人称四角武器存在）；完整 headless 回归 12 套件 exit 0。

## 第一人称座舱武器（已实现）

- `FirstPersonWeapons`（挂在机甲相机下）：左下 = 左手持武器、右下 = 右手持武器、左上 = 左肩武器、右上 = 右肩武器；3D 像素块小模型（手持缩放 0.30、肩部 0.20）**紧贴屏幕四角边缘**（部分出画），不挡准星，带轻微呼吸/移动晃动。
- 武器外形跟随配装左右臂的 `weapon_type`：自动机炮（六管加特林）/ 重炮（单管链炮）/ 光束步枪（白蓝高达步枪）。
- 仅本机激活机甲可见（`Mech.set_active` 控制显隐），配装变化时自动重建。

## 新机体：蓝白高达（已实现）

- **机体选择**：车库顶部新增「机体」预设按钮（游骑兵 / 堡垒 / 蓝白高达），整套替换 7 个槽位配装，可再逐槽位微调；选中状态按当前配装高亮，保存到本地配装（随 `set_loadout` 同步）。
- **新零件**（`src/mech/data/parts.json`）：`torso_gundam` / `arm_gundam`（光束步枪，伤害 30、弹匣 20）/ `legs_gundam` / `pack_gundam`。
- **外观**（`MechVisual`，`frame_style=gundam`）：按参考图体态重建——厚重肩甲 + 肩炮舱、收腰 + 裙甲、棱角长腿（宽站姿、膝/胫装甲、大脚）、小头 + 蓝色 V 字天线、绿色发光眼、胸口 / 肩关节 / 膝盖绿色荧光、背部推进单元与大型黑色机械锤；蓝白配色（白 `#e6ebf2` / 蓝 `#2f5fb3` / 绿光 `#3cff8a`）。实现于 `_build_gundam_frame`。
- **动作**：冲刺移动时机体呈半蹲前倾姿态（`Mech._process` 平滑倾斜机身）；远端玩家可见机体外观（本机第一人称仍隐藏自身机身，可见第一人称武器）。
- **枪口特效**：枪口火光改为黄橙色十字形发光片（`MechEffects.muzzle_flash`），带暖色点光。
- **附带修正**：通用机身的背包 / 推进器原本放在身前（-Z）并埋进胸口，已改到背后（+Z）；`run_e2e_flow` 改为按 `voxel_world` 组统计世界节点，不再依赖具体地图名。

## 肩部装备 / 多重锁定 / 自动瞄准 / 飞行与惯性（已实现）

- **肩部槽位**：配装新增 `left_shoulder` / `right_shoulder`（现在共 7 个槽位：躯干 / 左臂 / 右臂 / 腿部 / 背包 / 左肩 / 右肩）。零件：`shoulder_empty`（空挂架）、`shoulder_cannon`（肩炮，伤害 90、溅射 4、冷却 6 秒）、`shoulder_rockets`（火箭炮，伤害 35×12 齐射、溅射 2.5、冷却 8 秒）。蓝白高达预设：左肩火箭炮、右肩肩炮；堡垒：双肩炮。
- **肩部开火键**：`1` = 左肩，`2` = 右肩（`project.godot` 新增 `shoulder_left` / `shoulder_right`）。普通肩炮按下即开火；锁定型火箭炮按下进入锁定模式，再按同一键齐射 12 枚火箭并清除锁定框。
- **多重锁定**：锁定模式下，前方 ±65° 锥内的敌人出现**红色方框**，方框右下角显示当前武器名（如「火箭炮」）；方框内开始累计锁定进度（0.9 秒），锁定完成后即使移开视线方框也不消失（贴在屏幕边缘）；最多锁定 12 个目标，每次齐射 12 枚火箭按锁定目标轮流分配。
- **火箭炮弹道（导弹）**：齐射的 12 枚改为追踪导弹（`src/mech/rocket_missile.gd`）：发射后**先斜向上爬升**（顶点带随机水平偏移 → 随机弹道），随后**加速俯冲**落向目标；飞行中持续喷出尾气，命中时爆炸（`MechEffects.impact` 大特效）并由主机结算伤害 / 溅射；目标移动时会持续追踪。客户端只播放视觉导弹（RPC `apply_missiles_rpc`），伤害由主机结算。
- **弹道起点校准**：第一人称时手臂 / 肩部弹道起点改为第一人称四角武器模型的枪口（左下 / 右下 / 左上 / 右上，`get_muzzle_world` / `get_shoulder_muzzle` 优先取 `FirstPersonWeapons` 下的 `FPWMuzzle`），不再从隐藏机身的枪口发出。
- **自动瞄准（子弹集中）**：按 `Q` 切换自瞄后，开火方向改为指向当前锁定目标（`Mech.get_fire_direction()`），不再只是画锁定框；客户端开火请求同样携带该方向。
- **俯仰梯**：改为读取相机实际俯仰（`_camera_pitch_deg()`），带符号刻度（+10 / -10）与 `PITCH ±n` 数值读数；实测随鼠标视角变化（曾误以为静止，已加强显示）。
- **飞行 / 惯性物理**：
  - 长按 `Space` 消耗燃料上升 / 起飞（离地初速 5 m/s），松开后受重力下落（下落速度上限 42 m/s）；**全局重力倍率 1.7**，落地更快。
  - 燃料只在**落地**后回复；喷射（空格上升 / Ctrl 驻留）时按 `fuel_burn` 消耗；机甲生成时燃料加满。
  - 空中按住 `Ctrl` = 驻留（垂直速度归零并快速刹停水平速度）。
  - `Shift` 触发短时冲刺（初速 ×2.4，0.55 秒内回落到正常速度，冷却 0.9 秒），地面与空中均可使用，**每次冲刺消耗 20 点燃料**；按住 Shift 时目标速度乘 `boost_multiplier`。
  - 地面移动带惯性：速度平滑逼近目标速度（加速度 24 m/s²），松开方向键后缓慢滑停（摩擦 4.5 m/s²，滑冰感）；空中加速度 10、阻尼 1.2。
  - **镜头摇晃**：冲刺、落地（按下落速度）、受击（按伤害）时相机位置/旋转叠加随机抖动并随时间衰减（`_shake_strength`）。
  - 操作汇总：`WASD` 移动 · `Space` 长按起飞/上升 · `Ctrl` 驻留 · `Shift` 冲刺/加速（耗 20 燃料） · `Q` 自瞄开关 · `1/2` 左/右肩武器 · 鼠标左右键 左右臂开火 · `R` 装填。

## 地图选择与超平坦测试场（已实现）

- **地图选择**：主菜单新增「地图」按钮组（体素战场 / 超平坦测试场），选择写入 `user://settings.cfg` 的 `game/map_scene`，并经项目设置 `game/world_scene` 交给 `Main` 装载；多人时所有玩家需选相同地图。
- **超平坦测试场**（`src/world/flat_test_world.gd`）：方形混凝土地面 + 均匀网格伸缩缝（8m 间距）+ 低矮边界墙；`ProceduralSkyMaterial` 蓝天 + 固定种子生成的扁平云团 + 方向光阴影。碰撞仍为一整块凸面体 BoxShape3D，保证机甲可靠落地/移动。
- **修复**：机甲移动改为按自身朝向（`global_transform.basis`）变换本地移动意图，转向后 W/A/S/D 与视角一致（此前 `velocity` 直接使用本地坐标，转向后移动方向不匹配）。
