import SwiftData
import SwiftUI

struct HistoryView: View {
    @State private var searchText = ""
    @State private var selectedLevel: RiskLevel?
    @State private var limit = HistoryList.pageSize

    var body: some View {
        NavigationStack {
            HistoryList(searchText: searchText, selectedLevel: $selectedLevel, limit: $limit)
                .searchable(text: $searchText, prompt: "Rechercher dans les analyses")
                .navigationTitle("Historique")
                // Un nouveau filtre repart de la première page.
                .onChange(of: searchText) { limit = HistoryList.pageSize }
                .onChange(of: selectedLevel) { limit = HistoryList.pageSize }
        }
    }
}

/// Liste paginée : le tri, le filtre et la limite sont appliqués par la requête SwiftData,
/// pas en mémoire sur l'ensemble de l'historique.
private struct HistoryList: View {
    static let pageSize = 50

    @Environment(\.modelContext) private var modelContext
    @AppStorage("hideSensitiveHistory") private var hideSensitiveHistory = true
    @Query private var analyses: [SavedAnalysis]
    @Binding private var selectedLevel: RiskLevel?
    @Binding private var limit: Int
    private let isSearching: Bool
    @State private var showingDeleteConfirmation = false
    @State private var isDeleting = false
    @State private var errorMessage: String?

    init(searchText: String, selectedLevel: Binding<RiskLevel?>, limit: Binding<Int>) {
        _selectedLevel = selectedLevel
        _limit = limit
        isSearching = !searchText.isEmpty

        let hasLevel = selectedLevel.wrappedValue != nil
        let levelRaw = selectedLevel.wrappedValue?.rawValue ?? ""
        let hasSearch = !searchText.isEmpty
        var descriptor = FetchDescriptor<SavedAnalysis>(
            predicate: #Predicate {
                (!hasLevel || $0.riskLevelRaw == levelRaw)
                    && (!hasSearch || $0.textExcerpt.localizedStandardContains(searchText))
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit.wrappedValue
        // Seules les colonnes nécessaires aux lignes sont lues ; le texte et le JSON restent en base.
        descriptor.propertiesToFetch = [\.date, \.riskLevelRaw, \.shortExcerpt, \.isFavorite, \.score]
        _analyses = Query(descriptor)
    }

    private var isFiltering: Bool { isSearching || selectedLevel != nil }

    var body: some View {
        Group {
            if analyses.isEmpty && !isFiltering {
                EmptyHistoryView()
            } else {
                list
            }
        }
        .toolbar {
            if !analyses.isEmpty {
                Button("Tout supprimer", role: .destructive) {
                    showingDeleteConfirmation = true
                }
                .disabled(isDeleting)
            }
        }
        .confirmationDialog("Supprimer toutes les analyses ?", isPresented: $showingDeleteConfirmation) {
            Button("Tout supprimer", role: .destructive) {
                Task { await deleteAll() }
            }
        } message: {
            Text("Cette action est irréversible.")
        }
        .alert("Opération impossible", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var list: some View {
        List {
            Picker("Niveau de risque", selection: $selectedLevel) {
                Text("Tous les niveaux").tag(nil as RiskLevel?)
                ForEach(RiskLevel.allCases) { level in
                    Text(level.title).tag(level as RiskLevel?)
                }
            }
            .pickerStyle(.menu)

            if analyses.isEmpty {
                ContentUnavailableView.search
            }

            ForEach(analyses) { item in
                NavigationLink {
                    // Le détail n'est construit (et le JSON décodé) qu'à l'ouverture.
                    ResultView(
                        result: AnalysisResult(inputType: item.inputType, text: item.textExcerpt, score: item.score, signals: item.signals, actions: item.actions),
                        isSaved: true,
                        onSave: {}
                    )
                } label: {
                    HistoryRow(item: item, hideContent: hideSensitiveHistory)
                }
                .swipeActions(edge: .leading) {
                    Button {
                        item.isFavorite.toggle()
                        saveChanges()
                    } label: {
                        Label(item.isFavorite ? "Retirer des favoris" : "Ajouter aux favoris", systemImage: item.isFavorite ? "star.slash" : "star")
                    }
                    .tint(.yellow)
                }
            }
            .onDelete { offsets in
                for index in offsets { modelContext.delete(analyses[index]) }
                saveChanges()
            }

            if analyses.count >= limit {
                Button("Afficher plus d’analyses") { limit += Self.pageSize }
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
    }

    private func saveChanges() {
        do {
            try modelContext.save()
        } catch {
            errorMessage = "La modification n’a pas pu être enregistrée."
        }
    }

    /// Suppression groupée dans un contexte d'arrière-plan : l'interface reste fluide.
    private func deleteAll() async {
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await HistoryStore(modelContainer: modelContext.container).deleteAll()
        } catch {
            errorMessage = "L’historique n’a pas pu être effacé."
        }
    }
}

private struct HistoryRow: View {
    let item: SavedAnalysis
    let hideContent: Bool

    private static let dateStyle = Date.FormatStyle()
        .day().month().year().hour().minute()
        .locale(Locale(identifier: "fr_FR"))

    private var excerpt: String {
        item.shortExcerpt.isEmpty ? SavedAnalysis.makeShortExcerpt(from: item.textExcerpt) : item.shortExcerpt
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(item.riskLevel.title, systemImage: item.riskLevel.symbol)
                .font(.headline)
            Text(item.date, format: Self.dateStyle)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(hideContent ? "Contenu masqué" : excerpt)
                .lineLimit(2)
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: 44, alignment: .leading)
    }
}
