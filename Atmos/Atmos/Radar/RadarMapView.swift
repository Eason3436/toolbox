import AtmosCore
import MapKit
import SwiftUI
import UIKit

/// 貼在地圖上的一張雷達點陣（已經換成 Mercator 列距，直接畫進 boundingMapRect）。
final class RadarOverlay: NSObject, MKOverlay {
    let bounds: GeoBounds
    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect

    init(bounds: GeoBounds) {
        self.bounds = bounds
        coordinate = CLLocationCoordinate2D(latitude: (bounds.north + bounds.south) / 2, longitude: (bounds.east + bounds.west) / 2)
        let nw = MKMapPoint(CLLocationCoordinate2D(latitude: bounds.north, longitude: bounds.west))
        let se = MKMapPoint(CLLocationCoordinate2D(latitude: bounds.south, longitude: bounds.east))
        boundingMapRect = MKMapRect(x: nw.x, y: nw.y, width: se.x - nw.x, height: se.y - nw.y)
    }
}

final class RadarOverlayRenderer: MKOverlayRenderer {
    var image: CGImage? { didSet { if image !== oldValue { setNeedsDisplay() } } }
    var opacity: CGFloat = 0.8 { didSet { if opacity != oldValue { alpha = opacity } } }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let image else { return }
        let rect = self.rect(for: overlay.boundingMapRect)
        context.interpolationQuality = .medium
        UIGraphicsPushContext(context)
        UIImage(cgImage: image).draw(in: rect)
        UIGraphicsPopContext()
    }
}

/// 雷達地圖（MapKit）。SwiftUI 的 Map 不能貼自訂點陣，所以用 MKMapView。
struct RadarMapView: UIViewRepresentable {
    var image: CGImage?
    var bounds: GeoBounds?
    var opacity: Double
    var places: [Place]
    var focus: Coordinate?
    var recenterToken: Int
    var onTap: (Coordinate) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.pointOfInterestFilter = .excludingAll
        map.showsCompass = false
        map.overrideUserInterfaceStyle = .dark
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        config.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = config
        let c = focus ?? Coordinate(latitude: 23.7, longitude: 120.9)
        let span = focus == nil ? 4.2 : 1.6
        map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude),
                                         span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)), animated: false)
        // 不讓使用者滑到太遠：雷達只有台灣附近
        map.cameraBoundary = MKMapView.CameraBoundary(coordinateRegion: MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 24, longitude: 120.6),
            span: MKCoordinateSpan(latitudeDelta: 7, longitudeDelta: 7)))
        map.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 8_000, maxCenterCoordinateDistance: 1_400_000)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        map.addGestureRecognizer(tap)
        context.coordinator.recenterToken = recenterToken
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let co = context.coordinator
        co.onTap = onTap
        // 範圍變了才換 overlay；同一個範圍只換圖（不會閃）
        if let bounds {
            if co.overlay?.bounds != bounds {
                if let old = co.overlay { map.removeOverlay(old) }
                let o = RadarOverlay(bounds: bounds)
                co.overlay = o
                map.addOverlay(o, level: .aboveRoads)
            }
        } else if let old = co.overlay {
            map.removeOverlay(old)
            co.overlay = nil
        }
        co.image = image
        co.opacity = opacity
        if let o = co.overlay, let r = map.renderer(for: o) as? RadarOverlayRenderer {
            r.image = image
            r.opacity = CGFloat(opacity)
        }
        // 地點標記
        let existing = map.annotations.compactMap { $0 as? PlaceAnnotation }
        let wanted = places.filter { $0.kind == .town }
        if Set(existing.map(\.placeID)) != Set(wanted.map(\.id)) {
            map.removeAnnotations(existing)
            map.addAnnotations(wanted.compactMap(PlaceAnnotation.init))
        }
        if recenterToken != co.recenterToken {
            co.recenterToken = recenterToken
            if let c = focus {
                map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude),
                                                 span: MKCoordinateSpan(latitudeDelta: 1.2, longitudeDelta: 1.2)), animated: true)
            }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var overlay: RadarOverlay?
        var image: CGImage?
        var opacity: Double = 0.8
        var onTap: (Coordinate) -> Void
        var recenterToken = 0

        init(onTap: @escaping (Coordinate) -> Void) { self.onTap = onTap }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            let r = RadarOverlayRenderer(overlay: overlay)
            r.image = image
            r.opacity = CGFloat(opacity)
            r.alpha = CGFloat(opacity)
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let a = annotation as? PlaceAnnotation else { return nil }
            let v = mapView.dequeueReusableAnnotationView(withIdentifier: "place") as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: a, reuseIdentifier: "place")
            v.annotation = a
            v.markerTintColor = .systemIndigo
            v.glyphImage = UIImage(systemName: "mappin")
            v.displayPriority = .required
            return v
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let map = g.view as? MKMapView else { return }
            let c = map.convert(g.location(in: map), toCoordinateFrom: map)
            onTap(Coordinate(latitude: c.latitude, longitude: c.longitude))
        }
    }
}

final class PlaceAnnotation: NSObject, MKAnnotation {
    let placeID: String
    let coordinate: CLLocationCoordinate2D
    let title: String?

    init?(_ p: Place) {
        guard let c = p.coordinate else { return nil }
        placeID = p.id
        coordinate = CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)
        title = p.title
    }
}
