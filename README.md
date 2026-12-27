<p align="center">
  <img src="Icon/icon_1024.png" width="112" alt="GeoSketch 图标">
</p>

<h1 align="center">GeoSketch</h1>

<p align="center">
  给数学讲义、试卷和课件画图的几何画板<br>
  免费、开源，支持 macOS 和 Windows
</p>

<p align="center">
  <a href="https://github.com/Allen-Lofy/GeoSketch/releases/latest"><b>下载最新版</b></a>
  &nbsp;&nbsp;|&nbsp;&nbsp;
  <a href="docs/入门指南.md">入门指南</a>
  &nbsp;&nbsp;|&nbsp;&nbsp;
  <a href="docs/功能.md">全部功能</a>
  &nbsp;&nbsp;|&nbsp;&nbsp;
  QQ&nbsp;群&nbsp;972442239
</p>

<p align="center">
  <img src="docs/images/space.png" width="860" alt="三维画板：三棱锥补成长方体，作出外接球，右侧列出半径、表面积和体积的算法">
</p>

## 能画什么

<table>
<tr>
<td width="50%" valign="middle"><img src="docs/images/drag.gif" alt="拖动三角形的顶点，垂直平分线、外心和外接圆一起更新"></td>
<td width="50%" valign="middle"><img src="docs/images/tangent.gif" alt="切线沿着曲线滑动，斜率实时显示"></td>
</tr>
<tr>
<td valign="top"><b>平面几何</b><br>拖动任何一个点，垂线、交点、外接圆都跟着变。作图时按住一个键，就能吸到中点、垂足、平行和三角形的心。</td>
<td valign="top"><b>函数与数列</b><br>函数、参数方程、极坐标、隐函数、分段和周期函数、圆锥曲线；切线、零点、极值、定积分；数列的点列和蛛网图。</td>
</tr>
<tr>
<td width="50%" valign="middle"><img src="docs/images/net.gif" alt="正方体展开，换不同的剪法"></td>
<td width="50%" valign="middle"><img src="docs/images/surface.gif" alt="平面上下移动，和马鞍面的交线跟着变"></td>
</tr>
<tr>
<td valign="top"><b>立体几何</b><br>图形能转着看，虚实线自动更新。截面、线面角、二面角、外接球、三视图、展开图，直接给出根式值和算法。</td>
<td valign="top"><b>曲面</b><br>写出 z = f(x, y) 就能画，还有旋转面和参数曲面。用平面一截，交线就出来。</td>
</tr>
</table>

标注直接写 LaTeX，中文和公式可以混排，还能放进随图形变化的测量值。角度、面积和积分尽量给精确值，比如 $9\pi-4$ 。

## 画好以后

- **Word、WPS、PPT**：拷贝过去是清晰的图，拷回来还能接着改。
- **LaTeX、Typst**：导出 TikZ 或 CeTZ 代码，编译出来和画布上一样。
- **EduEditer**：互相复制，或者打开、导出 `.wsd`，图形两边都能编辑。
- **其他**：PNG、SVG、PDF；动画可以录成 MP4。

![左边是画布，右边是导出的 TikZ 编译结果](docs/images/tikz.png)

## 用 AI 画图

点右上角的 ✦，用一句话作图、改图，或者粘贴题目截图让它照着画。画出来的是普通图形，可以接着拖、接着改。用你自己的密钥，支持 DeepSeek、通义千问、Kimi 等，也支持本机的 Ollama。

Claude、Cursor 等支持 MCP 的软件也能直接操作 GeoSketch，见 [MCP 说明](docs/MCP.md)。

## 安装

从 [Releases](https://github.com/Allen-Lofy/GeoSketch/releases/latest) 下载。GeoSketch 没有购买苹果和微软的签名，第一次打开会被系统拦下来，按下面放行一次就行。

| | macOS | Windows |
|---|---|---|
| 系统 | macOS 14 或更新，Apple 芯片和 Intel 都行 | 64 位的 Windows 10 或 11 |
| 下载 | `.dmg`，打开后拖进“应用程序” | `Setup.exe`，双击安装；或者 `.zip`，**整个解压**后运行 `GeoSketch.exe` |
| 被拦截时 | 系统设置 → 隐私与安全性 → 仍要打开 | 更多信息 → 仍要运行 |

Mac 上如果提示“已损坏”，在终端运行：

```bash
xattr -dr com.apple.quarantine /Applications/GeoSketch.app
```

装好以后可以看[入门指南](docs/入门指南.md)，里面有界面说明、快捷键和 AI 密钥的填法。

## 反馈和参与

有问题或建议，到 [Issues](https://github.com/Allen-Lofy/GeoSketch/issues) 里提，或者加 QQ 群 **972442239**。想看代码或自己编译，见[开发说明](docs/开发.md)。

## 请作者喝杯咖啡

GeoSketch 免费，所有功能都不收费。觉得好用，可以用微信扫码请作者喝杯咖啡，完全自愿。

<p align="center">
  <img src="docs/images/sponsor-wechat.png" width="360" alt="微信赞赏码">
</p>

## 许可证

[AGPL-3.0](LICENSE)，另有[补充说明](LICENSE-ADDITIONAL.md)和[第三方声明](THIRD-PARTY-NOTICES.md)。

- 个人、学校、老师和培训机构都可以免费用，包括收费教学。
- 用它画的图归你自己，可以放进收费的讲义、试卷和出版物。
- 分发修改版，或者做成在线服务，要同样公开源码，并换一个名称和图标。

官方下载只有本仓库的 Releases，遇到收费的都是盗卖。
