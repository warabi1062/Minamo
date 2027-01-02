import CoreVideo
import Foundation
import ImageIO
import Testing
import MinamoShared
import UniformTypeIdentifiers
@testable import MinamoCore

struct RenderTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "minamo-" + UUID().uuidString)

    private struct Pixel: Equatable, CustomStringConvertible {
        var r: Int, g: Int, b: Int
        var description: String { "(\(r), \(g), \(b))" }
        func isClose(to other: Pixel, tolerance: Int = 2) -> Bool {
            abs(r - other.r) <= tolerance && abs(g - other.g) <= tolerance && abs(b - other.b) <= tolerance
        }
    }

    private final class Image {
        let buffer: CVPixelBuffer
        init(_ buffer: CVPixelBuffer) {
            self.buffer = buffer
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
        }
        deinit { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        subscript(x: Int, y: Int) -> Pixel {
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let offset = y * CVPixelBufferGetBytesPerRow(buffer) + x * 4
            return Pixel(r: Int(base[offset + 2]), g: Int(base[offset + 1]), b: Int(base[offset]))
        }
    }

    private func engine(filters: [String: String] = [:]) throws -> RenderEngine {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in filters {
            try text.write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        }
        let engine = try RenderEngine(userFilterFolder: folder)
        engine.filters.reloadAndWait()
        return engine
    }

    private func draw(_ engine: RenderEngine, _ document: Document) throws -> Image {
        engine.setDocument(document)
        return Image(try #require(engine.drawFrame(time: 0)).buffer)
    }

    private func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1, width: Int = 100, height: Int = 100) -> SourceKind {
        .color(ColorSettings(red: r, green: g, blue: b, alpha: a, width: width, height: height))
    }

    @Test func emptySceneIsBlack() throws {
        let image = try draw(try engine(), Document())
        #expect(image[0, 0] == Pixel(r: 0, g: 0, b: 0))
        #expect(image[1919, 1079] == Pixel(r: 0, g: 0, b: 0))
    }

    @Test func drawsTheGivenColorPositionAndSize() throws {
        var document = Document()
        document.addSource(name: "a", kind: color(0.5, 0.25, 1), placement: Placement(x: 200, y: 100, scaleX: 2, scaleY: 1))
        let image = try draw(try engine(), document)
        let expected = Pixel(r: 128, g: 64, b: 255)
        #expect(image[201, 101].isClose(to: expected), "\(image[201, 101])")
        #expect(image[398, 198].isClose(to: expected), "\(image[398, 198])")
        for (x, y) in [(198, 150), (401, 150), (300, 98), (300, 201)] {
            #expect(image[x, y] == Pixel(r: 0, g: 0, b: 0), "\(x), \(y)")
        }
    }

    @Test func firstItemIsInFrontAndHiddenOnesAreSkipped() throws {
        var document = Document()
        document.addSource(name: "Back", kind: color(1, 0, 0))
        let front = document.addSource(name: "Front", kind: color(0, 1, 0))
        let engine = try engine()
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 0, g: 255, b: 0))
        document.updateItem(front.id) { $0.isVisible = false }
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
        document.updateItem(front.id) { $0.isVisible = true }
        document.updateGraph { $0.moveInput(of: $0.output!.mainInput!, from: 1, to: 0) }
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
    }

    @Test func translucentWhiteOverWhiteStaysWhite() throws {
        var document = Document()
        document.addSource(name: "Background", kind: color(1, 1, 1))
        document.addSource(name: "Translucent", kind: color(1, 1, 1, 0.5))
        #expect(try draw(try engine(), document)[50, 50] == Pixel(r: 255, g: 255, b: 255))
    }

    private let half = "float4 filter(float2 uv, Input in) { float4 c = in.source(uv); c.rgb *= 0.5; return c; }"
    private let add = "// @param amount \"Amount\" 0 1 0.2\nfloat4 filter(float2 uv, Input in) { float4 c = in.source(uv); c.rgb += amount; return c; }"

    @Test func filtersApplyInConnectionOrder() throws {
        let engine = try engine(filters: ["half.metal": half, "add.metal": add])
        var document = Document()
        let item = document.addSource(name: "a", kind: color(0.4, 0.4, 0.4))
        let first = document.addFilter("half.metal", after: item.id)
        let second = document.addFilter("add.metal", after: first.id)
        // 0.4 / 2 + 0.2 = 0.4
        #expect(try draw(engine, document)[50, 50].isClose(to: Pixel(r: 102, g: 102, b: 102)))
        document.updateFilter(second.filterID) { $0.values["amount"] = 0.6 }
        #expect(try draw(engine, document)[50, 50].isClose(to: Pixel(r: 204, g: 204, b: 204)))
        document.updateGraph { $0.update(second.id) { $0.isSwitchedOn = false } }
        #expect(try draw(engine, document)[50, 50].isClose(to: Pixel(r: 51, g: 51, b: 51)))
    }

    @Test func connectedValuesDriveFiltersWithinRange() throws {
        let engine = try engine(filters: ["red.metal": """
            // @param level "Strength" 0 1 0
            float4 filter(float2 uv, Input in) { return float4(level, 0, 0, 1); }
            """])
        var document = Document()
        let item = document.addSource(name: "a", kind: color(0, 0, 1))
        let filter = document.addFilter("red.metal", after: item.id)
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 0, g: 0, b: 0))
        let value = document.addValue(0.5, to: InputSocket(node: filter.effect, parameter: "level"))
        #expect(try draw(engine, document)[50, 50].isClose(to: Pixel(r: 128, g: 0, b: 0)))
        document.updateValue(value.id, to: 9)
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
    }

    @Test func numberCyclesDriveFilters() throws {
        let engine = try engine(filters: ["red.metal": """
            // @param level "Strength" 0 1 1
            float4 filter(float2 uv, Input in) { return float4(level, 0, 0, 1); }
            """])
        var document = Document()
        let item = document.addSource(name: "a", kind: color(0, 0, 1))
        let filter = document.addFilter("red.metal", after: item.id)
        let cycle = document.addCycle(to: InputSocket(node: filter.effect, parameter: "level"))
        document.updateCycle(cycle.id, .intervalMinimum, to: 0.1)
        document.updateCycle(cycle.id, .intervalMaximum, to: 100)
        document.updateCycle(cycle.id, .valueMinimum, to: 0)
        document.updateCycle(cycle.id, .valueMaximum, to: 1)
        engine.setDocument(document)
        func red(at time: Double) throws -> Int { Image(try #require(engine.drawFrame(time: time)).buffer)[50, 50].r }
        let values = try (0..<8).map { step in
            engine.fireCycle(cycle.id)
            return try red(at: Double(step))
        }
        #expect(Set(values).count > 3)
    }

    @Test func filtersApplyOnlyWhileTheCycleIsOn() throws {
        let engine = try engine(filters: ["half.metal": half])
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 1, 1))
        let filter = document.addFilter("half.metal", after: item.id)
        let cycle = document.addSwitchCycle(to: InputSocket(switchOf: filter.id))
        for field in [CycleSettings.Field.lengthMaximum, .lengthMinimum] { document.updateCycle(cycle.id, field, to: 1) }
        engine.setDocument(document)
        func red(at time: Double) throws -> Int { Image(try #require(engine.drawFrame(time: time)).buffer)[50, 50].r }
        #expect(try red(at: 0) == 255)
        engine.fireCycle(cycle.id)
        #expect(try abs(red(at: 1) - 128) <= 2)
        #expect(try abs(red(at: 1.9) - 128) <= 2)
        #expect(try red(at: 2.1) == 255)
    }

    @Test func sourcesAndMergesFollowCyclesToo() throws {
        let engine = try engine()
        var document = Document()
        document.addSource(name: "Back", kind: color(1, 0, 0))
        let front = document.addSource(name: "Front", kind: color(0, 1, 0))
        let cycle = document.addSwitchCycle(to: InputSocket(switchOf: front.id))
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
        engine.fireCycle(cycle.id)
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 0, g: 255, b: 0))

        // While off, a merge node passes only its top input
        document = Document()
        document.addSource(name: "Back", kind: color(1, 0, 0, width: 200))
        document.addSource(name: "Front", kind: color(0, 1, 0))
        document.addSwitchCycle(to: InputSocket(switchOf: document.currentScene.graph.output!.mainInput!))
        let image = try draw(engine, document)
        #expect(image[50, 50] == Pixel(r: 0, g: 255, b: 0) && image[150, 50] == Pixel(r: 0, g: 0, b: 0))
    }

    /// An image whose color and opacity change smoothly. Transparent around the top left corner
    private let pattern = """
        float4 filter(float2 uv, Input in) { return float4(uv.x, uv.y, 1.0 - uv.x, smoothstep(0.3, 0.8, uv.x + uv.y)); }
        """

    /// A pattern on a white background, with a filter applied and run for 1 second
    private func patternImage(_ engine: RenderEngine, filter file: String?, strength: Double? = nil) throws -> Image {
        var document = Document()
        document.addSource(name: "White", kind: color(1, 1, 1, width: 640, height: 480))
        let item = document.addSource(name: "Pattern", kind: color(0, 0, 0, width: 640, height: 480))
        let pattern = document.addFilter("pattern.metal", after: item.id)
        if let file {
            let filter = document.addFilter(file, after: pattern.id)
            if let strength { document.updateFilter(filter.filterID) { $0.values["strength"] = strength } }
        }
        engine.setDocument(document)
        for frame in 0..<30 { _ = engine.drawFrame(time: Double(frame) / 30) }
        return Image(try #require(engine.drawFrame(time: 1)).buffer)
    }

    @Test(arguments: ["glitch", "scanlines", "mosaic", "hue", "wave", "neon", "trail", "feedback", "chromatic-aberration", "datamosh", "freeze", "corruption"])
    func zeroStrengthKeepsTheImageAndTransparencyNeverTurnsBlack(_ name: String) throws {
        let engine = try engine(filters: ["pattern.metal": pattern])
        let original = try patternImage(engine, filter: nil)
        let off = try patternImage(engine, filter: name + ".metal", strength: 0)
        let on = try patternImage(engine, filter: name + ".metal")
        var changed = 0, differences = 0
        for y in stride(from: 0, to: 480, by: 7) {
            for x in stride(from: 0, to: 640, by: 7) {
                if off[x, y] != original[x, y] { differences += 1 }
                if !on[x, y].isClose(to: original[x, y], tolerance: 8) { changed += 1 }
            }
        }
        #expect(differences == 0)
        // A trail and the remains of movement don't change a still image
        #expect(["trail", "datamosh", "freeze"].contains(name) ? changed == 0 : changed > 300, "\(changed)")
        #expect(on[5, 5].isClose(to: Pixel(r: 255, g: 255, b: 255)), "\(on[5, 5])")
    }

    @Test func builtInFiltersKeepTheImageAtZeroStrength() throws {
        let engine = try engine(filters: ["pattern.metal": pattern])
        let original = try patternImage(engine, filter: nil)
        let files = engine.filters.entries.filter { $0.definition?.parameters.contains { $0.name == "strength" } == true }.map(\.id)
        #expect(files.count >= 28)
        for file in files {
            let image = try patternImage(engine, filter: file, strength: 0)
            var differences = 0
            for y in stride(from: 0, to: 480, by: 7) {
                for x in stride(from: 0, to: 640, by: 7) where image[x, y] != original[x, y] { differences += 1 }
            }
            #expect(differences == 0, "\(file)")
        }
    }

    @Test func blurKeepsOpaqueEdgesAndCropOnlyCutsCorners() throws {
        let engine = try engine()
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 1, 1, width: 400, height: 200))
        let filter = document.addFilter("blur.metal", after: item.id)
        #expect(try draw(engine, document)[0, 0].isClose(to: Pixel(r: 255, g: 255, b: 255)))

        document.updateFilter(filter.filterID) { $0.file = "crop.metal"; $0.values = ["round": 1, "square": 1] }
        let image = try draw(engine, document)
        let white = Pixel(r: 255, g: 255, b: 255), black = Pixel(r: 0, g: 0, b: 0)
        #expect(image[200, 100] == white && image[200, 2] == white && image[102, 100] == white)
        #expect(image[90, 100] == black && image[110, 10] == black && image[0, 0] == black)
    }

    @Test func frameFollowsTheCropAndFillsOnlyTransparentAreas() throws {
        let engine = try engine()
        var document = Document()
        document.addSource(name: "Back", kind: color(0, 0, 1, width: 1920, height: 1080))
        let source = document.addSource(name: "a", kind: color(1, 0, 0, width: 400, height: 300), placement: Placement(x: 100))
        document.updateItem(source.id) { $0.crop = Crop(left: 100, right: 100) }
        let frame = document.addFilter("frame.metal", after: source.id)
        document.updateFilter(frame.filterID) {
            $0.values = ["width": 20, "round": 0.5, "red": 1, "green": 1, "blue": 1, "backRed": 0, "backGreen": 1, "backBlue": 0]
        }
        let white = Pixel(r: 255, g: 255, b: 255), blue = Pixel(r: 0, g: 0, b: 255)
        // The frame follows the edges of the remaining 200×300, and the image behind shows outside the corners
        let opaque = try draw(engine, document)
        for (x, y) in [(110, 150), (290, 150), (200, 10), (200, 290)] { #expect(opaque[x, y] == white, "\(x), \(y)") }
        for (x, y) in [(103, 3), (296, 296), (95, 150), (305, 150)] { #expect(opaque[x, y] == blue, "\(x), \(y)") }
        #expect(opaque[200, 150] == Pixel(r: 255, g: 0, b: 0))

        document.updateSource(document.sources[1].id) { $0.kind = color(1, 0, 0, 0, width: 400, height: 300) }
        #expect(try draw(engine, document)[200, 150] == Pixel(r: 0, g: 255, b: 0))
        document.updateFilter(frame.filterID) { $0.values["opacity"] = 0; $0.values["width"] = 0 }
        let empty = try draw(engine, document)
        #expect(empty[200, 150] == blue)
        #expect(empty[100, 150] == blue)
    }

    /// A red square turned sideways, 200 pixels wide with its center at (500, 500)
    private func turned(_ filters: [String], values: [String: Double], radius: Double = 0) throws -> Image {
        let engine = try engine()
        var document = Document()
        var last = document.addSource(name: "a", kind: color(1, 0, 0, width: 200, height: 200), placement: Placement(x: 400, y: 400)).id
        for file in filters {
            let filter = document.addFilter(file, after: last)
            document.updateFilter(filter.filterID) { $0.values = file == "rotate.metal" ? values.merging(["speed": 0]) { a, _ in a } : ["thickness": 100, "radius": radius] }
            last = filter.id
        }
        return try draw(engine, document)
    }

    @Test func rotationShowsTheSideOnlyOfImagesWithAThickness() throws {
        let black = Pixel(r: 0, g: 0, b: 0), red = Pixel(r: 255, g: 0, b: 0)
        let front = try turned(["rotate.metal"], values: [:])
        #expect(front[500, 500] == red && front[405, 405] == red && front[395, 500] == black)
        // Edge on, a thin card almost disappears, but a solid object shows its side, 100 pixels wide and darker
        let card = try turned(["rotate.metal"], values: ["angle": 90])
        #expect(card[480, 500] == black && card[520, 500] == black)
        let solid = try turned(["extrude.metal", "rotate.metal"], values: ["angle": 90])
        for x in [460, 500, 540] { #expect(solid[x, 500].r > 50 && solid[x, 500].r < 250 && solid[x, 500].g == 0, "\(solid[x, 500])") }
        #expect(solid[430, 500] == black && solid[570, 500] == black)
        // Rounded edges cut off the corners of the side
        let rounded = try turned(["extrude.metal", "rotate.metal"], values: ["angle": 90], radius: 50)
        #expect(solid[448, 391] != black && rounded[448, 391] == black && rounded[500, 500] != black)
        // Other filters in between keep the thickness
        #expect(try turned(["extrude.metal", "hue.metal", "rotate.metal"], values: ["angle": 90])[540, 500] != black)
    }

    @Test func rotationAxisCanBeChanged() throws {
        let black = Pixel(r: 0, g: 0, b: 0)
        // Turned by 60 degrees, the image gets narrower across the axis and keeps its length along it
        let y = try turned(["rotate.metal"], values: ["angle": 60]), x = try turned(["rotate.metal"], values: ["angle": 60, "axis": 90])
        #expect(y[500, 410] != black && y[420, 500] == black)
        #expect(x[410, 500] != black && x[500, 420] == black)
        // Around the line of sight, the corners move to the left and right, outside the original image
        let z = try turned(["rotate.metal"], values: ["angle": 45, "tilt": 90])
        #expect(z[370, 500] != black && z[410, 410] == black)
    }

    @Test func drawsTextAndKeepsItsCenterWhenItChanges() throws {
        let engine = try engine()
        var document = Document()
        let text = TextSettings("I", size: 300, red: 0, green: 1, blue: 0)
        let item = document.addSource(name: "t", kind: .text(text), placement: PlacementEditing.initial(for: text))
        let image = try draw(engine, document)
        #expect(image[960, 540] == Pixel(r: 0, g: 255, b: 0) && image[700, 540] == Pixel(r: 0, g: 0, b: 0))

        document.updateText(item.sourceID) { $0.text = "IIIIIII" }
        let size = try #require(TextProvider.size(of: TextSettings("IIIIIII", size: 300)))
        let center = document.currentScene.items[0].placement.frame(for: size)
        #expect(abs(center.midX - 960) < 1 && abs(center.midY - 540) < 1)
        #expect(try draw(engine, document)[960, 540] == Pixel(r: 0, g: 255, b: 0))

        #expect(TextProvider.size(of: TextSettings(" \n")) == nil)
        let long = try #require(TextProvider.size(of: TextSettings(String(repeating: "あ", count: 500), size: 1000)))
        #expect(long.width <= 4096 && long.width > 3900)
        #expect(try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document)) == document)
    }

    @Test func measuresTheDistanceFromTheOutline() throws {
        // Shows distances from -100 to 100 as brightness
        let show = "// @distance\n// @padding 50\nfloat4 filter(float2 uv, Input in) { return float4(float3((in.distance(uv) + 100.0) / 200.0), 1.0); }"
        let engine = try engine(filters: ["show.metal": show])
        var document = Document()
        // Solid up to its edges, and then with an outline of its own inside a margin
        let item = document.addSource(name: "a", kind: color(1, 0, 0, width: 200, height: 100), placement: Placement(x: 400, y: 400))
        document.addFilter("show.metal", after: item.id)
        let image = try draw(engine, document)
        func expect(_ x: Int, _ y: Int, _ distance: Double) {
            let wanted = (distance + 100) / 200 * 255
            #expect(abs(Double(image[x, y].r) - wanted) <= 3, "\(x), \(y): \(image[x, y]), not \(wanted)")
        }
        expect(500, 450, 50)
        expect(420, 450, 20)
        expect(500, 410, 10)
        expect(370, 450, -30)
        expect(370, 360, -50)
    }

    @Test func solidObjectsHaveNoHolesWhenSeenEdgeOn() throws {
        for (angle, radius) in [(90.0, 0.0), (90, 20), (-90, 20), (89, 20), (270 - 360, 50)] {
            let image = try turned(["extrude.metal", "rotate.metal"], values: ["angle": angle], radius: radius)
            for y in stride(from: 430, through: 570, by: 1) { #expect(image[500, y].r > 30, "\(angle), \(radius), \(y)") }
        }
    }

    @Test(arguments: ["depth", "round", "distance"]) func inputsNamedLikeNewValuesStillWork(_ name: String) throws {
        let engine = try engine(filters: ["own.metal": "// @input \(name) \"a\"\nfloat4 filter(float2 uv, Input in) { return in.\(name)(uv); }"])
        #expect(engine.filters.entries.first { $0.id == "own.metal" }?.error == nil)
    }

    @Test func chromaKeyRemovesOnlyGreen() throws {
        let engine = try engine()
        func center(_ r: Double, _ g: Double, _ b: Double) throws -> Pixel {
            var document = Document()
            let item = document.addSource(name: "a", kind: color(r, g, b))
            document.addFilter("chroma-key.metal", after: item.id)
            return try draw(engine, document)[50, 50]
        }
        // Green darkened by shadow is removed too
        for green in [(0.0, 1.0, 0.0), (0.1, 0.8, 0.15)] { #expect(try center(green.0, green.1, green.2) == Pixel(r: 0, g: 0, b: 0)) }
        for (r, g, b) in [(1.0, 0.8, 0.7), (0.5, 0.5, 0.5), (0.2, 0.3, 0.9), (0.0, 0.0, 0.0)] {
            #expect(try center(r, g, b).isClose(to: Pixel(r: Int(r * 255), g: Int(g * 255), b: Int(b * 255))))
        }
    }

    /// Whether applying `files` in series gives the same image as applying them in one stack node
    @Test(arguments: [
        ["half.metal", "add.metal"], ["add.metal", "half.metal"],
        // Mix filters that extend the margin, use the previous image, and draw behind
        ["count.metal", "shadow.metal", "count.metal", "outline.metal"], ["glitch.metal", "hue.metal", "shadow.metal", "speed-lines.metal", "pencil.metal"],
    ])
    func stackedEffectsMatchEffectsInSeries(files: [String]) throws {
        var serial = Document()
        let item = serial.addSource(name: "a", kind: color(0.2, 0.5, 0.7, width: 200, height: 200), placement: Placement(x: 60, y: 60, scaleX: 1.5, scaleY: 1.5))
        var stacked = serial
        var last = item.id
        for file in files { last = serial.addFilter(file, after: last).id }
        let node = stacked.addFilter(files[0], after: item.id)
        for file in files.dropFirst() { stacked.applyFilter(file, after: node.id) }
        #expect(stacked.currentScene.graph[node.id]?.effects.count == files.count)

        func frames(_ document: Document) throws -> Image {
            let engine = try engine(filters: ["half.metal": half, "add.metal": add, "count.metal": count])
            engine.setDocument(document)
            for frame in 0..<4 { _ = engine.drawFrame(time: Double(frame) / 30) }
            return Image(try #require(engine.drawFrame(time: 0.2)).buffer)
        }
        // Insert the effects directly into the video link one by one. Each goes right after the same node, so start with the last one
        var direct = stacked
        direct.updateGraph { graph in
            for effect in graph[node.id]!.effects.reversed() {
                graph.disconnectAll(from: effect)
                graph.insert(existing: effect, into: graph.links.first { $0.from == node.id }!)
            }
        }
        for effect in stacked.currentScene.graph[node.id]!.effects {
            #expect(direct.currentScene.graph[effect]?.mainInput != nil)
        }
        let a = try frames(serial), b = try frames(stacked), c = try frames(direct)
        var differences = 0
        for y in stride(from: 0, to: 480, by: 3) { for x in stride(from: 0, to: 480, by: 3) where a[x, y] != b[x, y] || a[x, y] != c[x, y] { differences += 1 } }
        #expect(differences == 0)
        #expect(b[200, 200] != Pixel(r: 0, g: 0, b: 0))
    }

    @Test func effectsCanBeTurnedOffOneByOne() throws {
        let engine = try engine(filters: ["half.metal": half, "add.metal": add, "behind.metal": behind])
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 0, 0))
        let node = document.addFilter("half.metal", after: item.id), first = node.effect
        let second = document.applyFilter("add.metal", after: node.id).effect
        let both = try draw(engine, document)[50, 50]
        document.updateGraph { $0.update(first) { $0.isSwitchedOn = false } }
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 255, g: 51, b: 51))
        document.updateGraph { $0.update(second) { $0.isSwitchedOn = false } }
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
        document.updateGraph { graph in for id in [first, second] { graph.update(id) { $0.isSwitchedOn = true } } }
        #expect(try draw(engine, document)[50, 50] == both)
        document.updateGraph { $0.update(node.id) { $0.isSwitchedOn = false } }
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
    }

    @Test func sharedEffectsKeepPreviousImagesSeparate() throws {
        let engine = try engine(filters: ["count.metal": count])
        var document = Document()
        let a = document.addSource(name: "a", kind: color(0, 0, 0)), b = document.addSource(name: "b", kind: color(0.1, 0, 0, width: 60, height: 60), placement: Placement(x: 300))
        let filter = document.addFilter("count.metal", after: a.id)
        func frames(_ document: Document) throws -> Image {
            engine.setDocument(Document())
            _ = engine.drawFrame(time: 0)
            engine.setDocument(document)
            for frame in 0..<3 { _ = engine.drawFrame(time: Double(frame) / 30) }
            return Image(try #require(engine.drawFrame(time: 0.1)).buffer)
        }
        let alone = try frames(document)
        let stack = document.addStack(after: b.id).id
        document.updateGraph { $0.connect(filter.effect, to: InputSocket(node: stack, effect: 0)) }
        let shared = try frames(document)
        #expect(shared[20, 50] == alone[20, 50] && alone[20, 50] != Pixel(r: 0, g: 0, b: 0))
        #expect(shared[310, 30].r > alone[310, 30].r)
    }

    @Test func slitScanCatchesUpWithinTheDelay() throws {
        let engine = try engine()
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 0, 0, width: 400, height: 400))
        let filter = document.addFilter("slit-scan.metal", after: item.id)
        document.updateFilter(filter.filterID) { $0.values = ["delay": 1, "count": 1] }
        engine.setDocument(document)
        for frame in 0..<45 { _ = engine.drawFrame(time: Double(frame) / 30) }
        document.updateSource(item.sourceID) { $0.kind = color(0, 0, 1, width: 400, height: 400) }
        engine.setDocument(document)
        func blueRows(until end: Int, from start: Int) throws -> Int {
            for frame in start..<end { _ = engine.drawFrame(time: Double(frame) / 30) }
            let image = Image(try #require(engine.drawFrame(time: Double(end) / 30)).buffer)
            return stride(from: 0, to: 400, by: 10).count { image[200, $0] == Pixel(r: 0, g: 0, b: 255) }
        }
        let half = try blueRows(until: 60, from: 45)
        #expect((15...28).contains(half), "\(half)")
        #expect(try blueRows(until: 80, from: 61) == 40)
    }

    /// Gets brighter by 0.2 every time. The previous image stays aligned even if the margin changes
    private let count = """
        // @previous
        // @param pad "Padding" 0 20 0
        // @padding pad
        float4 filter(float2 uv, Input in) {
            if (any(uv < 0.0) || any(uv > 1.0)) { return float4(0.0); }
            return float4(in.previous(uv).r + (uv.x < 0.5 ? 0.2 : 0.0), 0, 0, 1);
        }
        """

    @Test func previousImageStartsTransparentAfterAGap() throws {
        let engine = try engine(filters: ["count.metal": count])
        var document = Document()
        let item = document.addSource(name: "a", kind: color(0, 0, 0))
        let filter = document.addFilter("count.metal", after: item.id)
        let first = document.currentSceneID
        func expect(_ red: Int, line: Int = #line) throws {
            let image = try draw(engine, document)
            let values = [image[2, 50].r, image[47, 50].r, image[52, 50].r]
            #expect(zip(values, [red, red, 0]).allSatisfy { abs($0 - $1) <= 1 }, "line \(line): \(values)")
        }
        try expect(51)
        try expect(102)
        document.updateFilter(filter.filterID) { $0.values["pad"] = 20 }
        try expect(153)

        // After visiting another scene, no previous image remains
        document.duplicateScene(first)
        let second = document.currentSceneID
        try expect(51)
        document.currentSceneID = first
        try expect(51)
        document.currentSceneID = second
        try expect(51)
        try expect(102)

        // After turning it off and on again, and after the source changes size
        let copy = document.currentScene.graph.nodes.first { $0.isEffect }!.id
        document.updateGraph { $0.update(copy) { $0.isSwitchedOn = false } }
        try expect(0)
        document.updateGraph { $0.update(copy) { $0.isSwitchedOn = true } }
        try expect(51)
        document.updateSource(item.sourceID) { $0.kind = color(0, 0, 0, width: 104) }
        try expect(51)
    }

    @Test func trailsStayAndFade() throws {
        let engine = try engine(filters: ["pattern.metal": """
            // @param x "Position" 0 1 0
            float4 filter(float2 uv, Input in) { return abs(uv.x - x) < 0.2 ? float4(0, 0, 1, 1) : float4(0.0); }
            """])
        var document = Document()
        let item = document.addSource(name: "a", kind: color(0, 0, 0))
        let shape = document.addFilter("pattern.metal", after: item.id)
        document.addFilter("trail.metal", after: shape.id)
        for _ in 0..<30 { _ = try draw(engine, document) }
        #expect(try draw(engine, document)[10, 50].b > 250)
        document.updateFilter(shape.filterID) { $0.values["x"] = 1 }
        let moved = try draw(engine, document)
        #expect(moved[10, 50].b > 150 && moved[90, 50].b > 100)
        for _ in 0..<150 { _ = try draw(engine, document) }
        let last = try draw(engine, document)
        #expect(last[10, 50].b == 0 && last[90, 50].b > 250)
    }

    @Test func settingsCanBeSharedBySourcesAndTheOutput() throws {
        let engine = try engine(filters: ["add.metal": add])
        var document = Document()
        let a = document.addSource(name: "a", kind: color(0.2, 0.2, 0.2))
        let b = document.addSource(name: "b", kind: color(0.4, 0.4, 0.4), placement: Placement(x: 200))
        let filter = document.addFilter("add.metal", after: a.id)
        let copies = document.duplicateNodes([filter.id, filter.effect], linked: true)
        let copy = copies.first { document.currentScene.graph[$0]!.isStack }!, effect = copies.first { $0 != copy }!
        document.updateGraph { graph in
            graph.moveLink(from: copy, at: nil, to: graph.links.first { $0.from == b.id }!.to)
            graph.links.filter { $0.from == b.id }.forEach { graph.disconnect($0.to) }
            graph.moveLink(from: b.id, at: nil, to: InputSocket(node: copy, index: 0))
        }
        #expect(document.users(ofFilter: filter.filterID) == 2)
        document.updateFilter(filter.filterID) { $0.values["amount"] = 0.4 }
        var image = try draw(engine, document)
        #expect(image[50, 50].isClose(to: Pixel(r: 153, g: 153, b: 153)))
        #expect(image[250, 50].isClose(to: Pixel(r: 204, g: 204, b: 204)))

        document.makeFilterIndependent(effect)
        document.updateFilter(filter.filterID) { $0.values["amount"] = 0 }
        image = try draw(engine, document)
        #expect(image[50, 50].isClose(to: Pixel(r: 51, g: 51, b: 51)))
        #expect(image[250, 50].isClose(to: Pixel(r: 204, g: 204, b: 204)))
    }

    @Test func shadowAfterAMergeFollowsTheCombinedOutline() throws {
        var document = Document()
        document.addSource(name: "Background", kind: color(1, 1, 1, width: 1920, height: 1080))
        let a = document.addSource(name: "a", kind: color(1, 0, 0), placement: Placement(x: 300, y: 300))
        let b = document.addSource(name: "b", kind: color(0, 0, 1), placement: Placement(x: 400, y: 300))
        let group = document.addMerge()
        document.updateGraph { graph in
            for id in [a.id, b.id] {
                graph.moveLink(from: id, at: graph.links.first { $0.from == id }!.to, to: InputSocket(node: group.id, index: 0))
            }
            let main = graph.output!.mainInput!
            graph.connect(group.id, to: InputSocket(node: main, index: 0))
        }
        let shadow = document.addFilter("shadow.metal", after: group.id)
        document.updateFilter(shadow.filterID) { $0.values = ["offsetX": 30, "offsetY": 30, "blur": 0, "opacity": 1] }
        let image = try draw(try engine(), document)
        #expect(image[395, 350] == Pixel(r: 255, g: 0, b: 0))
        #expect(image[405, 350] == Pixel(r: 0, g: 0, b: 255))
        #expect(image[415, 415].isClose(to: Pixel(r: 0, g: 0, b: 0)))
        #expect(image[315, 415].isClose(to: Pixel(r: 255, g: 255, b: 255)))
    }

    @Test func masksLineUpAsSeenOnScreen() throws {
        var document = Document()
        let a = document.addSource(name: "a", kind: color(1, 0, 0), placement: Placement(x: 100, y: 100, scaleX: 4, scaleY: 4))
        let shape = document.addSource(name: "Shape", kind: color(1, 1, 1), placement: Placement(x: 200, y: 200))
        let mask = document.addFilter("mask.metal", after: a.id)
        document.updateGraph { graph in graph.links.filter { $0.from == shape.id }.forEach { graph.disconnect($0.to) } }
        let engine = try engine()
        #expect(try draw(engine, document)[150, 150] == Pixel(r: 255, g: 0, b: 0), "passes through until connected")

        document.updateGraph { $0.connect(shape.id, to: InputSocket(node: mask.effect, index: 1)) }
        let image = try draw(engine, document)
        #expect(image[250, 250] == Pixel(r: 255, g: 0, b: 0))
        for (x, y) in [(150, 150), (190, 250), (310, 250)] { #expect(image[x, y] == Pixel(r: 0, g: 0, b: 0), "\(x), \(y)") }
    }

    @Test func filtersApplyToTheCroppedShape() throws {
        let engine = try engine(filters: ["left.metal": "float4 filter(float2 uv, Input in) { return uv.x < 0.5 ? float4(0, 0, 1, 1) : in.source(uv); }"])
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 0, 0), placement: Placement(x: 200, y: 100, scaleX: 2, scaleY: 2))
        document.updateItem(item.id) { $0.crop = Crop(left: 10, top: 20, right: 40, bottom: 30) }
        let red = Pixel(r: 255, g: 0, b: 0), black = Pixel(r: 0, g: 0, b: 0)
        var image = try draw(engine, document)
        // 50×50 remains out of 100×100, placed at double size
        #expect(image[202, 102] == red && image[297, 197] == red)
        #expect(image[303, 150] == black && image[250, 203] == black && image[197, 150] == black)
        document.addFilter("left.metal", after: item.id)
        image = try draw(engine, document)
        #expect(image[240, 150] == Pixel(r: 0, g: 0, b: 255) && image[260, 150] == red)
    }

    @Test func sourcesConnectedDirectlyToTheOutputKeepTheirPlacement() throws {
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 0, 0), placement: Placement(x: 300, y: 0))
        let output = document.currentScene.graph.output!
        document.updateGraph { $0.connect(item.id, to: InputSocket(node: output.id, index: 0)) }
        let engine = try engine()
        let image = try draw(engine, document)
        #expect(image[350, 50] == Pixel(r: 255, g: 0, b: 0))
        #expect(image[50, 50] == Pixel(r: 0, g: 0, b: 0))
        document.updateGraph { $0.disconnect(InputSocket(node: output.id, index: 0)) }
        #expect(try draw(engine, document)[350, 50] == Pixel(r: 0, g: 0, b: 0))
    }

    @Test func outlinesExtendBeyondTheSourceWithoutShiftingIt() throws {
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 0, 0), placement: Placement(x: 300, y: 300))
        let outline = document.addFilter("outline.metal", after: item.id)
        document.updateFilter(outline.filterID) { $0.values = ["width": 20, "red": 0, "green": 1, "blue": 0] }
        let image = try draw(try engine(), document)
        #expect(image[350, 350] == Pixel(r: 255, g: 0, b: 0))
        #expect(image[301, 350].isClose(to: Pixel(r: 255, g: 0, b: 0)))
        for (x, y) in [(285, 350), (415, 350), (350, 285), (350, 415)] {
            #expect(image[x, y].isClose(to: Pixel(r: 0, g: 255, b: 0)), "\(x), \(y): \(image[x, y])")
        }
        #expect(image[275, 350] == Pixel(r: 0, g: 0, b: 0))
    }

    /// A green shadow that overlaps halfway
    private let behind = """
        // @behind
        // @padding 50
        float4 filter(float2 uv, Input in) { return float4(0, 1, 0, in.source(uv - 50.0 / in.size).a); }
        """

    @Test func behindFiltersCanOutputOnlyTheAddition() throws {
        let engine = try engine(filters: ["behind.metal": behind])
        var document = Document()
        document.addSource(name: "Background", kind: color(1, 1, 1, width: 1920, height: 1080))
        let item = document.addSource(name: "a", kind: color(1, 0, 0), placement: Placement(x: 300, y: 300))
        let filter = document.addFilter("behind.metal", after: item.id)
        let red = Pixel(r: 255, g: 0, b: 0), green = Pixel(r: 0, g: 255, b: 0), white = Pixel(r: 255, g: 255, b: 255)
        func expect(isOn: Bool, overlays: Bool, source: Pixel, overlap: Pixel, shadow: Pixel, line: Int = #line) throws {
            document.updateGraph { graph in
                graph.update(filter.id) { $0.isSwitchedOn = isOn }
                graph.updateEffect(filter.effect) { $0.overlaysOriginal = overlays }
            }
            let image = try draw(engine, document)
            #expect(image[325, 325] == source && image[375, 375] == overlap && image[425, 425] == shadow, "line \(line)")
        }
        try expect(isOn: true, overlays: true, source: red, overlap: red, shadow: green)
        // No hole is left where the original covered it
        try expect(isOn: true, overlays: false, source: white, overlap: green, shadow: green)
        try expect(isOn: false, overlays: true, source: red, overlap: red, shadow: white)
        try expect(isOn: false, overlays: false, source: white, overlap: white, shadow: white)

        // With an on/off cycle connected, only the addition appears now and then
        document.updateGraph { $0.update(filter.id) { $0.isSwitchedOn = true } }
        let cycle = document.addSwitchCycle(to: InputSocket(switchOf: filter.id))
        #expect(try draw(engine, document)[425, 425] == white)
        engine.fireCycle(cycle.id)
        #expect(try draw(engine, document)[425, 425] == green)
    }

    @Test func filtersOnTheShadowDoNotChangeTheOriginal() throws {
        let engine = try engine(filters: ["behind.metal": behind, "blue.metal": "float4 filter(float2 uv, Input in) { return float4(0, 0, 1, in.source(uv).a); }"])
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 0, 0), placement: Placement(x: 300, y: 300))
        let shadow = document.addFilter("behind.metal", after: item.id)
        document.addFilter("blue.metal", after: shadow.id)
        document.updateGraph { graph in
            graph.updateEffect(shadow.effect) { $0.overlaysOriginal = false }
            graph.connect(item.id, to: InputSocket(node: graph.output!.mainInput!, index: 1))
            graph.moveInput(of: graph.output!.mainInput!, from: 1, to: 0)
        }
        let image = try draw(engine, document)
        #expect(image[325, 325] == Pixel(r: 255, g: 0, b: 0) && image[375, 375] == Pixel(r: 255, g: 0, b: 0))
        #expect(image[425, 425] == Pixel(r: 0, g: 0, b: 255))
    }

    @Test func additionOnlyNodesNeverShowTheOriginal() throws {
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 0, 0))
        let filter = document.addFilter("missing.metal", after: item.id)
        let engine = try engine(filters: ["plain.metal": "float4 filter(float2 uv, Input in) { return in.source(uv); }"])
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
        document.updateGraph { $0.updateEffect(filter.effect) { $0.overlaysOriginal = false } }
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 0, g: 0, b: 0))
        // Once `@behind` is removed from the filter, the switch chosen earlier isn't used
        document.updateFilter(filter.filterID) { $0.file = "plain.metal" }
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
    }

    @Test func filtersAfterAMergeCoverTheCanvasWithoutResizing() throws {
        let engine = try engine(filters: [
            "invert.metal": "// @padding 50\nfloat4 filter(float2 uv, Input in) { float4 c = in.source(uv); c.rgb = 1.0 - c.rgb; return c; }",
        ])
        var document = Document()
        document.addSource(name: "a", kind: color(1, 0, 0))
        document.addSource(name: "Background", kind: color(0, 0, 0, width: 1920, height: 1080))
        document.updateGraph { $0.moveInput(of: $0.output!.mainInput!, from: 0, to: 1) }
        document.addFilter("invert.metal", after: document.currentScene.graph.output!.id)
        let image = try draw(engine, document)
        #expect(image[50, 50] == Pixel(r: 0, g: 255, b: 255))
        #expect(image[99, 99] == Pixel(r: 0, g: 255, b: 255))
        #expect(image[101, 101] == Pixel(r: 255, g: 255, b: 255))
        #expect(image[0, 0] == Pixel(r: 0, g: 255, b: 255))
    }

    @Test func missingFiltersAreSkipped() throws {
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 0, 0))
        document.addFilter("missing.metal", after: item.id)
        #expect(try draw(try engine(), document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
    }

    @Test func imagesAreUprightWithCleanTranslucentEdges() async throws {
        // The top half is opaque blue, and the bottom half is translucent white
        let url = folder.appending(path: "image.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let context = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 20, width: 40, height: 20))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))

        var document = Document()
        document.addSource(name: "White", kind: color(1, 1, 1))
        let item = document.addSource(name: "Image", kind: .image(ImageSettings(path: url.path)))
        let engine = try engine()
        engine.setDocument(document)
        for _ in 0..<100 where engine.drawFrame(time: 0)?.1[item.sourceID]?.status != .ready {
            try await Task.sleep(for: .milliseconds(20))
        }
        let (buffer, infos, _) = try #require(engine.drawFrame(time: 0))
        #expect(infos[item.sourceID]?.size == CGSize(width: 40, height: 40))
        let image = Image(buffer)
        #expect(image[20, 5] == Pixel(r: 0, g: 0, b: 255))
        #expect(image[20, 35].isClose(to: Pixel(r: 255, g: 255, b: 255)))
    }

    /// An image large enough to be scaled down when loading, and one recorded sideways
    @Test(arguments: [(width: 6000, height: 4000, orientation: 1), (width: 3000, height: 2000, orientation: 6)])
    func largeImagesFitTheCanvasFromTheStart(_ image: (width: Int, height: Int, orientation: Int)) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "large-\(image.orientation).jpg")
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(
            destination, context.makeImage()!, [kCGImagePropertyOrientation: image.orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        var document = Document()
        let item = document.addSource(name: "Image", kind: .image(ImageSettings(path: url.path)))
        let engine = try engine()
        engine.setDocument(document)
        for _ in 0..<250 where engine.drawFrame(time: 0)?.1[item.sourceID]?.status != .ready {
            try await Task.sleep(for: .milliseconds(20))
        }
        let size = try #require(engine.drawFrame(time: 0)?.1[item.sourceID]?.size)
        #expect(ImageProvider.loadedSize(of: url) == size)
        #expect(PlacementEditing.initial(forImageAt: url) == PlacementEditing.fit(size))
    }

    @Test func videoKeepsRunningAt30fps() async throws {
        let engine = try engine()
        let counter = FrameCounter()
        engine.start { _, _ in counter.add() }
        try await Task.sleep(for: .seconds(0.5))
        let rate = try await counter.rate(over: 2)
        engine.stop()
        #expect((28...32).contains(rate), "\(rate)")
    }
}
