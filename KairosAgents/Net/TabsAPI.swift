import Foundation
import Observation

nonisolated struct PhoneTabLabel: Codable, Equatable, Identifiable, Sendable {
    let slug: String
    let name: String
    let iconSVG: String?
    var id: String { slug }
}

nonisolated struct PhoneTab: Decodable, Sendable {
    let slug: String
    let name: String
    let iconSVG: String?
    let kind: String
    let hasView: Bool
    let style: String
    let routes: [PhoneTabRoute]

    enum CodingKeys: String, CodingKey {
        case slug, name, kind, style, routes
        case iconSVG = "icon_svg"
        case hasView = "has_view"
    }

    var label: PhoneTabLabel { PhoneTabLabel(slug: slug, name: name, iconSVG: iconSVG) }
}

extension APIClient {
    func phoneTabs() async throws -> [PhoneTab] {
        let request = try urlRequest("GET", "/api/phone/tabs")
        let (data, response) = try await TabWebSession.shared.data(for: request)
        try Self.check(response, body: data)
        return try JSONDecoder().decode([PhoneTab].self, from: data)
    }

    func turnOffPhoneTab(_ tab: PhoneTab) async throws {
        let action: YouSettingsRequest
        if tab.kind == "prebuilt" {
            let slug = try YouSettingsWire.segment(tab.slug)
            action = YouSettingsRequest(method: "POST", path: "/api/system/tab-templates/\(slug)", json: ["enabled": false])
        } else {
            action = try YouSettingsChange.tabOff(slug: tab.slug, name: tab.name).request()
        }
        var request = try urlRequest(action.method, action.path)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: action.json ?? [:])
        let (data, response) = try await TabWebSession.shared.data(for: request)
        try Self.check(response, body: data)
    }
}

@Observable
final class TabsStore {
    static let shared = TabsStore()

    private struct Cache: Codable {
        let owner: String
        let tabs: [PhoneTabLabel]
    }

    private static let cacheKey = "phoneTabLabels"
    private var owner: String?
    private var entries: [PhoneTab] = []
    private var saved: [PhoneTabLabel] = []
    private var hasList = false
    private var loadedClient: APIClient?
    private(set) var isLoading = false
    private(set) var problem: String?
    private var requestID = 0
    @ObservationIgnored private var pending: Task<Void, Never>?

    static var account: String? {
        guard let desktop = Connection.shared.desktop else { return nil }
        // Bind both the cache and pins to the pairing, even if the address and username are reused.
        return [desktop.address, desktop.username, desktop.deviceId]
            .map { "\($0.utf8.count):\($0)" }.joined()
    }

    var labels: [PhoneTabLabel] {
        guard let account = Self.account, Connection.shared.state != .signedOut else { return [] }
        return owner == account ? saved : Self.cached(for: account)
    }

    var offline: Bool {
        if case .offline = Connection.shared.state { return true }
        return problem == TabPageState.offline.line && owner == Self.account
    }

    func entry(_ slug: String) -> PhoneTab? {
        guard owner == Self.account, let loadedClient, loadedClient === Connection.shared.client else { return nil }
        return entries.first { $0.slug == slug }
    }

    func refresh() async {
        let account = Self.account
        if owner != account {
            owner = account
            saved = account.map { Self.cached(for: $0) } ?? []
            entries = []
            loadedClient = nil
            hasList = false
            problem = nil
            cancelRefresh()
        }
        guard let account, let client = Connection.shared.client else {
            isLoading = false
            return
        }
        if let pending { await pending.value; return }
        requestID += 1
        let request = requestID
        isLoading = true
        let pending = Task { await read(client, account: account, request: request) }
        self.pending = pending
        await pending.value
    }

    private func read(_ client: APIClient, account: String, request: Int) async {
        defer {
            if requestID == request {
                isLoading = false
                pending = nil
            }
        }
        do {
            let received = try await client.phoneTabs()
            guard requestID == request, account == Self.account, client === Connection.shared.client else { return }
            var slugs = Set<String>()
            entries = received.filter { TabWebPolicy.validSlug($0.slug) && slugs.insert($0.slug).inserted }
            loadedClient = client
            saved = entries.map(\.label)
            hasList = true
            problem = nil
            saveLabels()
        } catch {
            guard requestID == request, account == Self.account, client === Connection.shared.client,
                  !Task.isCancelled else { return }
            let api = error as? APIError ?? (error as? URLError).map(APIError.from)
            if api?.isOffline == true {
                problem = TabPageState.offline.line
            } else {
                problem = api?.plain ?? "Your tabs could not be read."
            }
            if let api { Connection.shared.note(api) }
        }
    }

    var waiting: Bool {
        Connection.shared.state == .connecting || (isLoading && !hasList && saved.isEmpty)
    }

    func refreshAfterTurningOff(_ slug: String) async {
        cancelRefresh()
        entries.removeAll { $0.slug == slug }
        saved.removeAll { $0.slug == slug }
        saveLabels()
        await refresh()
    }

    func forget() {
        cancelRefresh()
        owner = nil
        entries = []
        saved = []
        loadedClient = nil
        hasList = false
        isLoading = false
        problem = nil
        UserDefaults.standard.removeObject(forKey: Self.cacheKey)
    }

    private func cancelRefresh() {
        requestID += 1
        pending?.cancel()
        pending = nil
        isLoading = false
    }

    private func saveLabels() {
        if let owner, let data = try? JSONEncoder().encode(Cache(owner: owner, tabs: saved)) {
            UserDefaults.standard.set(data, forKey: Self.cacheKey)
        }
    }

    private static func cached(for account: String) -> [PhoneTabLabel] {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let cache = try? JSONDecoder().decode(Cache.self, from: data),
              cache.owner == account else { return [] }
        return cache.tabs
    }
}
