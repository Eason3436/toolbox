import SwiftUI

/// 導覽目的地
struct Route: Hashable {
    enum Kind: Hashable {
        case page
        /// 資料來源（資料庫的列）
        case dataSource
        /// child_database 區塊給的是資料庫 ID，要先找出資料來源
        case database
    }

    var kind: Kind
    var id: String
    /// 從首頁卡片打開時用 zoom 轉場，從來源延伸出去
    var zoom = false
    /// 打開就進入編輯（新增的筆記）
    var edit = false

    static func page(_ id: String, zoom: Bool = false, edit: Bool = false) -> Route { Route(kind: .page, id: id, zoom: zoom, edit: edit) }

    static func record(_ record: PageRecord, zoom: Bool = false) -> Route {
        switch record.kind {
        case .page: Route(kind: .page, id: record.notionID, zoom: zoom)
        case .dataSource: Route(kind: .dataSource, id: record.notionID, zoom: zoom)
        case .database: Route(kind: .database, id: record.notionID, zoom: zoom)
        }
    }
}

extension EnvironmentValues {
    /// 在目前分頁的導覽堆疊推入新頁（內文連結、子頁面）
    @Entry var openRoute: (Route) -> Void = { _ in }
    /// zoom 轉場用的 namespace
    @Entry var zoomNamespace: Namespace.ID? = nil
}

/// 一個分頁自己的導覽堆疊。切換分頁不會重設，也不會重新載入
struct TabStack<Root: View>: View {
    @ViewBuilder var root: () -> Root
    @State private var path: [Route] = []
    @Namespace private var zoom

    var body: some View {
        NavigationStack(path: $path) {
            root()
                .navigationDestination(for: Route.self) { route in
                    RouteDestination(route: route)
                        .modifier(ZoomDestination(route: route, namespace: zoom))
                }
        }
        .environment(\.openRoute) { route in path.append(route) }
        .environment(\.zoomNamespace, zoom)
        .environment(\.openURL, OpenURLAction { url in
            if let id = AppLink.pageID(from: url) {
                path.append(.page(id))
                return .handled
            }
            return .systemAction
        })
    }
}

private struct ZoomDestination: ViewModifier {
    let route: Route
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if route.zoom {
            content.navigationTransition(.zoom(sourceID: route, in: namespace))
        } else {
            content
        }
    }
}

extension View {
    /// 標記 zoom 轉場的來源（首頁卡片）
    @ViewBuilder
    func zoomSource(_ route: Route, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedTransitionSource(id: route, in: namespace)
        } else {
            self
        }
    }
}

struct RouteDestination: View {
    let route: Route

    var body: some View {
        switch route.kind {
        case .page: PageScreen(routeID: route.id, startEditing: route.edit)
        case .dataSource: DatabaseView(dataSourceID: route.id)
        case .database: DatabaseResolverView(databaseID: route.id)
        }
    }
}
