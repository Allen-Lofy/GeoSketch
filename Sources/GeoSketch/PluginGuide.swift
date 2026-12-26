/// 插件程序怎么写。界面里“拷贝给 AI 的说明”就是这一份，docs/插件说明.md 里也有
enum PluginGuide {
    static let sample = """
    // @name 拟合直线
    // @help 选中几个点，作出最小二乘直线
    function run(geo) {
      const p = geo.selected("point")
      if (p.length < 2) throw new Error("先选中两个以上的点")
      const n = p.length
      const mx = p.reduce((s, q) => s + q.x, 0) / n
      const my = p.reduce((s, q) => s + q.y, 0) / n
      const k = p.reduce((s, q) => s + (q.x - mx) * (q.y - my), 0) / p.reduce((s, q) => s + (q.x - mx) ** 2, 0)
      const name = geo.unique("f")
      return {
        script: `${name} = function("${geo.num(k)}*x+(${geo.num(my - k * mx)})")`,
        message: `斜率约为 ${k.toFixed(3)}`,
      }
    }

    """

    static let text = #"""
    # 给 GeoSketch 写插件程序

    GeoSketch 是一个几何画板。插件程序是一段 JavaScript：读画板上的图形，交回“构造脚本”或文件内容。请按下面的格式写，只给出完整的程序。

    ## 格式

    ```js
    // @name 拟合直线
    // @help 选中几个点，作出最小二乘直线
    // @author 某人
    // @version 1.0
    // @kind draw
    // @param n:int 5 3..20 边数
    // @param r 2 0.. 半径
    // @param type 实线|虚线 线型
    // @param title:text "标题" 图的标题
    function run(geo) {
      return 'A = (0, 0)'
    }
    ```

    开头的注释只有 @name 必须写。

    - `@kind draw`：作图，交回构造脚本。不写就是它。
    - `@kind export svg`：导出，交回文件内容，存成这种扩展名。
    - `@kind import csv txt`：导入，先让用户选一个这些扩展名的文件，交回构造脚本。
    - `@param 名字 默认值 [最小..最大] 显示的名字`：运行前让用户填。默认写数或式子；名字后加 `:int` 是整数，加 `:text` 是文字；默认值写成 `甲|乙` 是几个里选一个。

    ## run(geo) 能用什么

    - `geo.params.名字`：用户填的值，数已经算好。
    - `geo.selection`、`geo.selected("point")`：选中的对象，按选的先后。种类有 point、line、circle、arc、conic、polygon、function、slider、text、angle 等。
    - `geo.objects`、`geo.find("A")`：全部对象。
    - `geo.unique("P")`：画板上没用过的名字。新建对象时用它，免得改掉已有的。
    - `geo.num(x)`：把小数写成脚本里能用的样子。
    - `geo.view`：看得见的范围，xmin、xmax、ymin、ymax。
    - `geo.script`：整张图的构造脚本。
    - 导入时：`geo.file.name`、`geo.file.text`、`geo.file.bytes`。
    - 导出时：`geo.svg`（整张图的 SVG）、`geo.size`（宽、高）、`geo.shapes`（SVG 里的每个图形，坐标以磅为单位、y 向下）。每个图形有 `type`（line、polyline、polygon、rect、circle、ellipse、path、text、image）、`object`（属于哪个对象）、SVG 的属性（x1、points、d、fill、stroke、strokeWidth、strokeDasharray……），文字还有 `text`。

    每个对象都有 `name`、`kind`、`visible`、`selected`、`free`（能自由拖动）、`script`（构造脚本里的那一行）、`color`、`width`、`dash`，再按种类有：

    | 种类 | 字段 |
    |---|---|
    | point、text | x、y |
    | line | type（segment、line、ray、vector）、points（两点）、length |
    | circle | x、y（圆心）、radius |
    | arc | x、y、radius、start、sweep（弧度，逆时针） |
    | polygon | points |
    | conic | type（ellipse、hyperbola、parabola）、x、y、a、b、angle |
    | function | expression；选中时还有 points（看得见的一段，401 个点） |
    | slider | value、min、max、step |

    ## 交回什么

    - 一段文字：构造脚本或文件内容。
    - `{ script, message }`、`{ text, message }`、`{ bytes, message }`：message 显示给用户，bytes 是 Uint8Array。
    - `throw new Error("先选中两个点")`：告诉用户哪里不对。

    程序最多运行 5 秒，不能联网，不能用 document、window。作图的程序一次运行是一步撤销；脚本里给已有的名字赋值会改掉那个对象。

    ## 构造脚本

    一行一个对象，可以直接用画板上已有的名字：

    ```
    A = (0, 0)
    B = (4, 0)
    s = segment(A, B)
    l = line(A, B)
    v = vector(A, B)
    M = midpoint(A, B)
    c = circle(A, B)
    d = circleRadius(A, 2)
    t = polygon(A, B, C)
    P = pointOnCircle(c, 0.5)
    X = intersection(l, c, 0)
    h = perpendicular(l, C)
    p = parallel(l, C)
    f = function("x^2-2*x")
    g = parametric("cos(t)", "sin(t)", 0, 6.283)
    k = slider(1, -5, 5, 0.1, 0, 4)
    T = text(1, 2) [label="\text{说明} x^2"]
    ```

    行末可以加样式：`[color=red, width=2, dash=dashed, fill=0.2, label="P_1", showLabel=false, hidden]`。
    """#
}
