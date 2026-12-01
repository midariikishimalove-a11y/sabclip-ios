import SwiftUI
import Combine
import AVKit
import Photos
import LocalAuthentication
import UIKit

private let purple = Color(red: 0.78, green: 0.60, blue: 0.98)
private let ink = Color(red: 0.075, green: 0.051, blue: 0.105)
private let panel = Color(red: 0.15, green: 0.10, blue: 0.21)

struct Clip: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let filename: String
    let bytes: Int64
    let modified: Double
    var detail: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + "  ·  " + Date(timeIntervalSince1970: modified).formatted(date: .abbreviated, time: .shortened) }
}
struct ClipResponse: Codable { let clips: [Clip] }
struct ShareItem: Identifiable { let id = UUID(); let url: URL }
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
@MainActor final class Library: ObservableObject {
    @Published var clips: [Clip] = []
    @Published var saved: [Clip] = []
    @Published var favorites: Set<String> = []
    @Published var loading = false
    @Published var online = false
    @Published var busy: Set<String> = []
    @Published var message: String? = nil
    @Published var share: ShareItem? = nil
    @AppStorage("serverURL") var server = ""
    private let fm = FileManager.default
    private var folder: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Clips", isDirectory: true) }
    private var index: URL { folder.appendingPathComponent("index.json") }
    init() {
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: index), let decoded = try? JSONDecoder().decode([Clip].self, from: data) { saved = decoded.filter { fm.fileExists(atPath: localURL($0).path) } }
        favorites = Set(UserDefaults.standard.stringArray(forKey: "favorites") ?? [])
    }
    var base: URL? {
        guard let u = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines)), u.scheme == "https", let host = u.host, host.lowercased().hasSuffix(".ts.net"), u.user == nil, u.password == nil, u.query == nil, u.fragment == nil else { return nil }
        return u
    }
    func endpoint(_ kind: String, _ clip: Clip) -> URL? { base?.appendingPathComponent(kind).appendingPathComponent(clip.id) }
    func localURL(_ clip: Clip) -> URL {
        let safeID = clip.id.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let ext = URL(fileURLWithPath: clip.filename).pathExtension.lowercased().filter { $0.isASCII && $0.isLetter || $0.isNumber }
        return folder.appendingPathComponent(safeID + "." + (ext.isEmpty ? "mp4" : ext))
    }
    func isSaved(_ c: Clip) -> Bool { saved.contains { $0.id == c.id } && fm.fileExists(atPath: localURL(c).path) }
    func playback(_ c: Clip) -> URL? { isSaved(c) ? localURL(c) : endpoint("media", c) }
    func toggleFavorite(_ c: Clip) { if favorites.contains(c.id) { favorites.remove(c.id) } else { favorites.insert(c.id) }; UserDefaults.standard.set(Array(favorites), forKey: "favorites") }
    func refresh() async {
        guard !loading, let base else { return }
        loading = true; defer { loading = false }
        do {
            var req = URLRequest(url: base.appendingPathComponent("api/v1/clips")); req.timeoutInterval = 12; req.cachePolicy = .reloadIgnoringLocalCacheData
            let (data,response) = try await URLSession.shared.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            clips = try JSONDecoder().decode(ClipResponse.self, from: data).clips
            online = true
        } catch { online = false }
    }
    private func persist() { if let data = try? JSONEncoder().encode(saved) { try? data.write(to: index, options: .atomic) } }
    func download(_ c: Clip) async {
        guard !isSaved(c), !busy.contains(c.id), let url = endpoint("download", c) else { return }
        busy.insert(c.id); defer { busy.remove(c.id) }
        do {
            let (temp,response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let actual = (try fm.attributesOfItem(atPath: temp.path)[.size] as? NSNumber)?.int64Value
            guard actual == c.bytes else { throw URLError(.cannotDecodeContentData) }
            let dest = localURL(c)
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: temp, to: dest)
            saved.removeAll { $0.id == c.id }; saved.insert(c, at: 0); persist()
        } catch { message = "Não foi possível baixar. Confira o Tailscale e tente novamente. \(error.localizedDescription)" }
    }
    func remove(_ c: Clip) { do { try fm.removeItem(at: localURL(c)); saved.removeAll { $0.id == c.id }; persist() } catch { message = error.localizedDescription } }
    func savePhotos(_ c: Clip) async {
        if !isSaved(c) { await download(c) }; guard isSaved(c) else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { message = "Permita adicionar fotos em Ajustes do iPhone."; return }
        do {
            let url = localURL(c)
            guard UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(url.path) else { message = "Formato incompatível com Fotos. O original está disponível em Baixados."; return }
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
            message = "Clipe salvo na galeria!"
        } catch { message = "Não foi possível salvar em Fotos: \(error.localizedDescription)" }
    }
    func shareClip(_ c: Clip) async { if !isSaved(c) { await download(c) }; if isSaved(c) { share = ShareItem(url: localURL(c)) } }
}

@main struct SabClipApp: App {
    @StateObject private var library = Library()
    var body: some Scene { WindowGroup { RootView().environmentObject(library).preferredColorScheme(.dark).tint(purple) } }
}
struct RootView: View {
    @EnvironmentObject var lib: Library
    @Environment(\.scenePhase) var phase
    @AppStorage("lockEnabled") private var lockEnabled = false
    @State private var unlocked = false
    @State private var tab = 0
    private let timer = Timer.publish(every: 20, on: .main, in: .common).autoconnect()
    var body: some View {
        Group {
            if lockEnabled && !unlocked {
                VStack(spacing: 22) { Image("SabrinaLogo").resizable().scaledToFit().frame(width: 118, height: 118); Text("SabClip protegido").font(.title.bold()); Button("Desbloquear") { authenticate() }.buttonStyle(.borderedProminent) }.frame(maxWidth: .infinity,maxHeight: .infinity).background(ink)
            } else {
                TabView(selection: $tab) {
                    ClipList(mode: 0).tabItem { Label("Clipes", systemImage: "film.stack") }.tag(0)
                    ClipList(mode: 1).tabItem { Label("Baixados", systemImage: "arrow.down.circle") }.tag(1)
                    ClipList(mode: 2).tabItem { Label("Favoritos", systemImage: "heart") }.tag(2)
                    SettingsView().tabItem { Label("Ajustes", systemImage: "gearshape") }.tag(3)
                }
            }
        }
        .task { if lib.base == nil { tab = 3 }; await lib.refresh() }
        .onReceive(timer) { _ in if phase == .active { Task { await lib.refresh() } } }
        .onChange(of: phase) { value in if value == .background && lockEnabled { unlocked = false }; if value == .active { Task { await lib.refresh() } } }
        .onChange(of: lockEnabled) { value in unlocked = !value; if value { authenticate() } }
        .alert("SabClip", isPresented: Binding(get: { lib.message != nil }, set: { if !$0 { lib.message = nil } })) { Button("OK", role: .cancel) { lib.message = nil } } message: { Text(lib.message ?? "") }
        .sheet(item: $lib.share) { ShareSheet(url: $0.url) }
    }
    private func authenticate() { let context = LAContext(); var error: NSError?; if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) { context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Desbloquear seus clipes") { ok,_ in DispatchQueue.main.async { unlocked = ok } } } else { lib.message = "Configure o código do iPhone para usar o bloqueio." } }
}
struct ClipList: View {
    @EnvironmentObject var lib: Library
    let mode: Int
    @State private var query = ""
    var title: String { mode == 1 ? "Baixados" : mode == 2 ? "Favoritos" : "Meus clipes" }
    var items: [Clip] {
        let all = mode == 1 ? lib.saved : mode == 2 ? (lib.clips + lib.saved.filter { s in !lib.clips.contains { $0.id == s.id } }).filter { lib.favorites.contains($0.id) } : lib.clips
        return all.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        NavigationStack {
            ScrollView { VStack(alignment: .leading, spacing: 16) {
                if mode == 0 { HStack(spacing: 12) { Image("SabrinaLogo").resizable().scaledToFit().frame(width: 66, height: 66).accessibilityHidden(true); VStack(alignment: .leading, spacing: 4) { Text("SabClip").font(.title2.bold()); Text("Sua biblioteca de clipes").font(.caption).foregroundStyle(.secondary) }; Spacer() }; HStack { Circle().fill(lib.online ? Color.green : Color.orange).frame(width: 8,height: 8); Text(lib.online ? "Conectado ao computador" : "Sem conexão • confira o Tailscale"); Spacer(); if lib.loading { ProgressView() } }.font(.caption).foregroundStyle(.secondary) }
                Text("\(items.count) clipes").font(.subheadline).foregroundStyle(.secondary)
                if items.isEmpty { VStack(spacing: 12) { Image(systemName: mode == 1 ? "arrow.down.circle" : "film").font(.system(size: 48)).foregroundStyle(purple); Text(mode == 1 ? "Nenhum clipe baixado" : "Nenhum clipe encontrado").font(.headline) }.frame(maxWidth: .infinity).padding(40) }
                LazyVStack(spacing: 14) { ForEach(items) { clip in ClipCard(clip: clip) } }
            }.padding(16) }.background(ink).navigationTitle(title).searchable(text: $query, prompt: "Buscar clipes").refreshable { await lib.refresh() }.toolbar { if mode == 0 { Button { Task { await lib.refresh() } } label: { Image(systemName: "arrow.clockwise") } } }
        }
    }
}
struct ClipCard: View {
    @EnvironmentObject var lib: Library
    let clip: Clip
    @State private var confirmRemove = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink { PlayerScreen(clip: clip) } label: {
                ZStack { RoundedRectangle(cornerRadius: 14).fill(panel); if let url = lib.endpoint("thumb", clip), lib.online { AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.clear } }; Image(systemName: "play.circle.fill").font(.system(size: 48)).foregroundStyle(.white).shadow(radius: 8) }.aspectRatio(16/9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(.plain)
            HStack { Text(clip.name).font(.headline).lineLimit(2); Spacer(); Button { lib.toggleFavorite(clip) } label: { Image(systemName: lib.favorites.contains(clip.id) ? "heart.fill" : "heart").font(.title3) }.buttonStyle(.plain).foregroundStyle(purple).accessibilityLabel("Favorito") }
            Text(clip.detail).font(.caption).foregroundStyle(.secondary)
            HStack { Button { Task { await lib.download(clip) } } label: { HStack { if lib.busy.contains(clip.id) { ProgressView() } else { Image(systemName: lib.isSaved(clip) ? "checkmark.circle" : "arrow.down.circle") }; Text(lib.isSaved(clip) ? "Baixado" : "Baixar") }.frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).disabled(lib.busy.contains(clip.id) || lib.isSaved(clip))
                Menu { Button { Task { await lib.savePhotos(clip) } } label: { Label("Salvar em Fotos", systemImage: "photo.on.rectangle") }; Button { Task { await lib.shareClip(clip) } } label: { Label("Compartilhar vídeo", systemImage: "square.and.arrow.up") }; if lib.isSaved(clip) { Button(role: .destructive) { confirmRemove = true } label: { Label("Remover do iPhone", systemImage: "trash") } } } label: { Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44,height: 44) }.disabled(lib.busy.contains(clip.id))
            }
        }.padding(12).background(panel, in: RoundedRectangle(cornerRadius: 20)).confirmationDialog("Remover apenas a cópia do iPhone?", isPresented: $confirmRemove, titleVisibility: .visible) { Button("Remover", role: .destructive) { lib.remove(clip) } }
    }
}
struct PlayerScreen: View {
    @EnvironmentObject var lib: Library
    let clip: Clip
    @State private var player: AVPlayer? = nil
    var body: some View { ScrollView { VStack(alignment: .leading, spacing: 20) { if let player { VideoPlayer(player: player).aspectRatio(16/9, contentMode: .fit) } else { Text("Vídeo indisponível") }; Text(clip.name).font(.title2.bold()); Text(clip.detail).foregroundStyle(.secondary); Button { Task { await lib.savePhotos(clip) } } label: { Label("Salvar na galeria", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent); Button { Task { await lib.shareClip(clip) } } label: { Label("Compartilhar vídeo", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }.buttonStyle(.bordered); Text("Se o formato original não for compatível com o iOS, use Baixar para manter o arquivo.").font(.caption).foregroundStyle(.secondary) }.padding(16) }.background(ink).navigationTitle("Reproduzir").navigationBarTitleDisplayMode(.inline).task { if let url = lib.playback(clip) { player = AVPlayer(url: url); player?.play() } }.onDisappear { player?.pause(); player = nil } }
}
struct SettingsView: View {
    @EnvironmentObject var lib: Library
    @AppStorage("lockEnabled") private var lockEnabled = false
    @State private var input = ""
    var body: some View { NavigationStack { Form { Section("Servidor privado") { TextField("https://seu-pc.ts.net/", text: $input).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled(); Button("Salvar e conectar") { lib.server = input; Task { await lib.refresh(); lib.message = lib.online ? "Conectado! Abra a aba Clipes." : "Não foi possível conectar. Verifique o endereço, o Tailscale e a atualização da API." } }; Text("Use o endereço HTTPS que já abre a biblioteca no Safari. Mantenha o Tailscale conectado.").font(.caption) }; Section("Privacidade") { Toggle("Bloquear com Face ID ou código", isOn: $lockEnabled) }; Section("Sobre") { HStack(spacing: 12) { Image("SabrinaLogo").resizable().scaledToFit().frame(width: 52, height: 52).accessibilityHidden(true); Text("SabClip · iOS 1.0") }; Text("A biblioteca e os originais permanecem no seu computador. As cópias baixadas ficam neste iPhone.").font(.caption) } }.navigationTitle("Ajustes").onAppear { input = lib.server } } }
}
