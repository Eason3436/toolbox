import XCTest
@testable import AtmosCore

final class GridTests: XCTestCase {
    /// 真實檔頭（2026-12-10 S3 下載）：值的起點 byte 位置與參數。
    func testRealHeaders() throws {
        let qpf = try Fixture.data("F-B0046-001.head.txt")
        XCTAssertEqual(GridFormat.valuesBase(header: qpf), 1326)
        let h = try XCTUnwrap(GridHeader.parse(qpf))
        XCTAssertEqual(h.spec, .rainfall)
        XCTAssertEqual(h.dateTime, date("2026-12-10T20:40:00+08:00"))

        let radar = try Fixture.data("O-A0059-001.head.txt")
        XCTAssertEqual(GridFormat.valuesBase(header: radar), 1371)
        XCTAssertEqual(GridHeader.parse(radar)?.spec, .radar)

        // O-B0045 第一格是 "0.000E+00"（沒有前導空白），起點要往前算 1
        let qpe = try Fixture.data("O-B0045-001.head.txt")
        XCTAssertEqual(GridFormat.valuesBase(header: qpe), 1398)
        XCTAssertEqual(GridHeader.parse(qpe)?.spec, .rainfall)
    }

    func testDatumShiftMovesAboutHalfACell() {
        // 臺北測站：TWD67 25.039439, 121.506628 → WGS84 25.037658, 121.514853（CWA 同時提供）
        let w = Datum.wgs84(fromTWD67: Coordinate(latitude: 25.039439, longitude: 121.506628))
        XCTAssertEqual(w.latitude, 25.037658, accuracy: 0.0006)
        XCTAssertEqual(w.longitude, 121.514853, accuracy: 0.0006)
    }

    func testCellLookupUsesTWD67() throws {
        let spec = GridSpec.rainfall
        // 格點 (280, 400) 中心：TWD67 經度 118+280*0.0125=121.5、緯度 20+400*0.0125=25.0
        let center = spec.coordinate(of: GridCell(x: 280, y: 400))
        XCTAssertEqual(center.longitude, 121.5 + Datum.twd67ToWGS84Longitude, accuracy: 1e-9)
        XCTAssertEqual(spec.cell(containing: center), GridCell(x: 280, y: 400))
        // 不換算基準直接用 GPS 會差一格以上
        let naive = Int(((center.longitude - 118) / 0.0125).rounded())
        XCTAssertEqual(naive, 281)
        XCTAssertNil(spec.cell(containing: Coordinate(latitude: 10, longitude: 121)))
    }

    func testSentinels() {
        XCTAssertNil(GridProduct.radarReflectivity.interpret(-999))
        XCTAssertEqual(GridProduct.radarReflectivity.interpret(-99), 0)
        XCTAssertEqual(GridProduct.radarReflectivity.interpret(32.5), 32.5)
        XCTAssertEqual(GridProduct.rainfallForecast1h.interpret(-99), 0)
        XCTAssertNil(GridProduct.rainfallEstimate1h.interpret(-1))
        XCTAssertEqual(GridProduct.rainfallEstimate1h.interpret(0), 0)
    }

    func testDecodeTolerantOfQuotesAndTags() {
        XCTAssertEqual(GridFormat.decode(Data("\"0.000E+00, 1.250E+01".utf8)), [0, 12.5])
        XCTAssertEqual(GridFormat.decode(Data(">-9.990E+02,-9.900E+01".utf8)), [-999, -99])
    }

    func testRangeReadJSONMatchesFullDecode() async throws {
        let spec = GridSpec(originLongitude: 118, originLatitude: 20, resolution: 0.0125, nx: 441, ny: 561)
        // 第一格是正數（測前導空白被去掉的情況）
        let file = makeGridFile(json: true, spec: spec, dateTime: "2026-12-10T20:30:00+08:00") { x, y in
            (x + y) % 7 == 0 ? -99 : Double((x * 31 + y * 17) % 400) / 10 + 0.1
        }
        let source = MemorySource(file)
        let reader = GridReader(source: source, product: .rainfallForecast1h)
        let window = spec.window(around: GridCell(x: 0, y: 0), radius: 3)  // 含第一格
        let slice = try await reader.read(window)
        XCTAssertEqual(slice.dateTime, date("2026-12-10T20:30:00+08:00"))
        for y in window.y0...window.y1 {
            for x in window.x0...window.x1 {
                let raw = (x + y) % 7 == 0 ? -99 : Double((x * 31 + y * 17) % 400) / 10 + 0.1
                XCTAssertEqual(slice[x, y]!, GridProduct.rainfallForecast1h.interpret(raw)!, accuracy: 0.051, "\(x),\(y)")
            }
        }
        // 只讀了檔頭＋每列一段，不是整個檔
        let read = source.requests.reduce(0) { $0 + $1.count }
        XCTAssertLessThan(read, file.count / 50)
    }

    func testRangeReadXMLMiddleOfGrid() async throws {
        let spec = GridSpec(originLongitude: 115, originLatitude: 18, resolution: 0.0125, nx: 921, ny: 881)
        let file = makeGridFile(json: false, spec: spec, dateTime: "2026-12-10T20:40:00+08:00") { x, y in
            x < 5 ? -999 : (x == 500 && y == 560 ? 42.5 : -99)
        }
        let reader = GridReader(source: MemorySource(file), product: .radarReflectivity)
        let slice = try await reader.read(spec.window(around: GridCell(x: 500, y: 560), radius: 4))
        XCTAssertEqual(slice[500, 560], 42.5)
        XCTAssertEqual(slice[501, 560], 0)  // -99 → 沒有回波
        XCTAssertEqual(slice.maximum(around: GridCell(x: 502, y: 561), radius: 2), 42.5)
    }

    func testWrongGridIsRejected() async throws {
        let spec = GridSpec(originLongitude: 118, originLatitude: 20, resolution: 0.0125, nx: 441, ny: 561)
        let file = makeGridFile(json: true, spec: spec, dateTime: "2026-12-10T20:30:00+08:00") { _, _ in 0 }
        let reader = GridReader(source: MemorySource(file), product: .radarReflectivity)
        do {
            _ = try await reader.read(GridWindow(x0: 0, y0: 0, width: 2, height: 2))
            XCTFail("should throw")
        } catch let e as GridReadError {
            XCTAssertEqual(e, .gridMismatch)
        }
    }

    func testSciFormatMatchesCWA() {
        XCTAssertEqual(sci(-99), "-9.900E+01")
        XCTAssertEqual(sci(-999), "-9.990E+02")
        XCTAssertEqual(sci(12.5), " 1.250E+01")
        XCTAssertEqual(sci(0.1), " 1.000E-01")
        XCTAssertEqual(sci(0), " 0.000E+00")
    }
}
