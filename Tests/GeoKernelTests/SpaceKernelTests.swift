import Foundation
import Testing
@testable import GeoKernel

private let construction = #"""
scene("原题")
view(preset=oblique)
axes3(grid=true,ticks=true,maxz=6,negative=true,dashHidden=false)
a = slider(2,0,5,0.1,10,20)
A = point3(0,0,0)
B = point3(2,0,0)
C = point3(0,2,0)
D = point3(0,0,a)
p = plane(A,B,C) [fill=0.4, color=blue]
q = planePointLine(D,l)
l = line3(A,B)
m = line3(D,E)
E = point3(0,2,a)
g = polygon3(A,B,C)
c = cube(A,2)
k = parallelPlane(Z,p)
Z = midpoint3(A,D)
sec = section3(c,k)
T = text3(20,50,"体积 {{volume(c)}}")
scene("补形",current=true)
view(yaw=15,pitch=25,cx=1,cy=2,cz=3,distance=20,scale=40)
A = point3(0,0,0)
B = point3(1,0,0)
C = point3(0,1,0)
D = point3(0,0,1)
s = segment3(A,B) [color=red, dash=dashed, label="s_0", hidden, locked]
l = line3(A,D)
r = ray3(A,C)
v = vector3(A,D)
p = plane(A,B,C)
q = planePerpendicular(A,s)
j = intersectPlanes(p,q)
H = foot3(D,p)
L = perp3(D,p)
m = perpLine3(D,s)
b = parallel3(D,s)
Y = intersectLines(r,l)
X = intersectLinePlane(l,p)
K = division3(A,D,3,2)
G = polygon3(A,B,C)
c = prismFrom(G,vector=v)
c1 = prismFrom(G,2)
c2 = pyramidFrom(G,D)
c3 = box(none,1,2,3,ox=3)
c4 = prism3(A,5,2,3,ax=1)
c5 = pyramid3(A,4,2,3)
c6 = cylinder3(A,1,3)
c7 = cone3(A,2,3)
c8 = frustum3(A,2,1,3)
c9 = sphere3(A,2)
F = onFace3(c3,0,0.5,0.5)
U = onEdge3(c3,1,0.5)
V = vertex3(c3,2)
W = onLine3(s,0.5)
R = onPlane3(p,1,2)
"""#

@Test func spaceScriptAndDocument() throws {
    let board = try ConstructionScript.parseSpace(construction)
    let script = ConstructionScript.export(board)
    let copy = try ConstructionScript.parseSpace(script)
    #expect(ConstructionScript.export(copy) == script)
    #expect(copy.current == 1)
    #expect(copy.scenes[0].view.preset == .oblique)
    #expect(copy.scenes[1].view.preset == nil)
    #expect(copy.scenes[1].view == board.scenes[1].view)
    #expect(copy.scenes[0].axes == board.scenes[0].axes)
    for scene in copy.scenes {
        let g = SpaceSolver.solve(scene)
        for o in scene.objects where o.definition.kind != .text && o.definition.kind != .slider {
            #expect(g[o.id] != .undefined, "\(o.name) 未定义")
        }
    }
    let decoder = JSONDecoder(), encoder = JSONEncoder()
    var sketch = try decoder.decode(Sketch.self, from: Data(#"{"formatVersion":1}"#.utf8))
    #expect(sketch.space == nil)
    sketch.space = board
    let data = try encoder.encode(sketch)
    #expect(try decoder.decode(Sketch.self, from: data) == sketch)
    #expect(String(decoding: data, as: UTF8.self).contains(#""formatVersion":2"#))
    sketch.space = nil
    #expect(sketch.formatVersion == 1)
    let partial = try decoder.decode(Sketch.self, from: Data(#"{"space":{"scenes":[{"view":{},"axes":{},"objects":[{}]}]}}"#.utf8))
    #expect(partial.space?.scenes.first?.view == SpaceView())
    #expect(partial.space?.scenes.first?.objects.first?.name == "A")
    #expect(throws: ScriptError.self) { try ConstructionScript.parseSpace("s=segment3(A,B)") }
}

@Test func spaceExpressionsAndMeasurements() throws {
    var scene = try ConstructionScript.parseSpace(construction).scenes[0]
    let test = SpaceObject(name: "N", definition: .point(x: "area(sec)", y: "dist(A,D)", z: "volume(c)"))
    scene.objects.insert(test, at: 0)
    let g = SpaceSolver.solve(scene, variables: ["a": 3])
    let ctx = EvalContext.of(scene, geometry: g, variables: ["a": 3])
    #expect(g[test.id] == .point(Vec3(4, 3, 8)))
    #expect(DynamicText.substitute("{{x(B)}} {{y(C)}} {{z(D)}} {{a}} {{area(g)}}", context: ctx) == "2 2 3 3 2")
    #expect(DynamicText.substitute("{{dist(C,l)}} {{dist(D,p)}} {{dist(l,m)}}", context: ctx) == "2 3 3")
    #expect(DynamicText.substitute("{{angle3(l,m)}} {{angle3(l,p)}} {{angle3(p,q)}}", context: ctx) == "90 0 90")
}

@Test func spaceDegeneraciesAndCycles() throws {
    let scene = try ConstructionScript.parseSpace("""
    A=point3(0,0,0); B=point3(1,0,0); C=point3(0,0,1); D=point3(0,1,1)
    s=segment3(A,B); l=line3(C,D); E=intersectLines(s,l); F=onLine3(s,2)
    p=plane(A,B,F); q=plane(A,A,C); X=midpoint3(Y,B); Y=midpoint3(X,A)
    W=point3("z(X)",0,0); Z=perpLine3(A,s)
    """).scenes[0]
    let g = SpaceSolver.solve(scene)
    for o in scene.objects.dropFirst(6) { #expect(g[o.id] == .undefined) }
    #expect(scene.nextName(for: .line(a: UUID(), b: UUID())) == "a")
    #expect(scene.nextName(for: .solid(.init())) == "c1")
    #expect(scene.nextName(for: .polygon([])) == "p1")
}

@Test func spaceSectionsAndVolumes() throws {
    for kind in SolidKind.allCases {
        let s = SpaceSolidSpec(kind: kind, axis: .unitX, width: 2, depth: 2, height: 2)
        let mesh = try #require(SpaceMesh.make(s, at: .zero))
        let points = try #require(mesh.section(at: .unitX, normal: .unitX))
        #expect(points.allSatisfy { abs($0.x - 1) < 1e-8 })
        #expect(points.count == (kind.isRound ? 48 : 4))
        let expected: Double
        switch kind {
        case .cuboid: expected = 8
        case .prism: expected = 16
        case .pyramid: expected = 16 / 3
        case .cylinder: expected = 8 * .pi
        case .cone: expected = 8 * .pi / 3
        case .frustum: expected = 14 * .pi / 3
        case .sphere: expected = 32 * .pi / 3
        }
        #expect(abs(mesh.volume - expected) < 1e-8)
    }
    let base = [Vec3.zero, Vec3(3,0,0), Vec3(3,1,0), Vec3(1,1,0), Vec3(1,3,0), Vec3(0,3,0)]
    let mesh = try #require(SpaceMesh.extrude(base, by: .unitZ))
    let section = try #require(mesh.section(at: Vec3(0,0,0.5), normal: .unitZ))
    #expect(section.count == 6)
    #expect(abs(spaceAreaVector(section).length - 5) < 1e-8)
}

@Test func spaceNamedMeasureDependencies() throws {
    let scene = try ConstructionScript.parseSpace("""
    A=point3(0,0,0); B=point3(1,0,0); C=point3(0,1,2)
    e=line3(A,B); D=point3("dist(C,e)","z(C)^2","e")
    """).scenes[0]
    let g = SpaceSolver.solve(scene)
    let p = try #require(g[scene.objects[4].id]?.asPoint)
    #expect(abs(p.x - sqrt(5)) < 1e-10)
    #expect(p.y == 4)
    #expect(abs(p.z - exp(1)) < 1e-10)
    let expr = try ExprParser.parse("z(2+1)^2")
    #expect(try expr.evaluate(EvalContext(variables: ["z": 2])) == 18)
}

@Test func spaceCurvedAttachments() throws {
    let cylinder = try #require(SpaceMesh.make(.init(kind: .cylinder), at: .zero))
    let rim = try #require(cylinder.point(on: .edge(index: 0, t: 0.5)))
    let side = try #require(cylinder.point(on: .face(index: 2, u: 0.5, v: 0.5)))
    #expect(abs(rim.length - 2) < 1e-10)
    #expect(abs(hypot(side.x, side.y) - 2) < 1e-10)
    #expect(abs(side.z - 1.5) < 1e-10)
    let sphere = try #require(SpaceMesh.make(.init(kind: .sphere), at: .zero))
    let p = try #require(sphere.point(on: .face(index: 0, u: 0.2, v: 0.3)))
    #expect(abs(p.length - 2) < 1e-10)
}
