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

## 实现要求

- **像素块拼装**：在游戏内用体素/像素块（voxel 方块）按上述结构拼出这两门炮的形状，不依赖外部贴图。
- **图 1 单管链炮**：军绿弧形装甲底座 + 枪灰机匣 + 左侧细长枪管 + 后方螺旋缓冲弹簧 + 右上弧形弹链。
- **图 2 六管加特林**：深灰方形机匣 + 右侧 6 根平行枪管集束 + U 型弯曲弹链。
- **射击反馈（补充）**：当前装备射击缺少反馈，需要补充：
  1. 子弹弹道（可见的飞行轨迹/曳光）；
  2. 命中判定与命中反馈（命中特效、伤害数字/命中标记）；
  3. 环境反馈（命中地形/敌人的破坏、枪口火光、后坐、供弹链运动等）。
