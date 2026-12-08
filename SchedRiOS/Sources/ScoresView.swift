import SwiftUI

struct ScoresView: View {
    @State private var items: [ScoreRecord] = []
    @State private var isLoading = false
    @State private var errorText: String?

    private struct TermGroup: Identifiable {
        let id: String
        let rows: [ScoreRecord]
    }

    private var groups: [TermGroup] {
        let dict = Dictionary(grouping: items, by: { $0.term })
        return dict.keys.sorted(by: >).map { key in
            TermGroup(id: key.isEmpty ? "未标注学期" : key, rows: dict[key] ?? [])
        }
    }

    private var creditTotal: Double {
        items.compactMap { Double($0.credit) }.reduce(0, +)
    }

    private var weightedGPA: Double? {
        let pairs = items.compactMap { row -> (Double, Double)? in
            guard let credit = Double(row.credit), let gpa = Double(row.gpa) else { return nil }
            return (credit, gpa)
        }
        let credits = pairs.map { $0.0 }.reduce(0, +)
        guard credits > 0 else { return nil }
        let sum = pairs.map { $0.0 * $0.1 }.reduce(0, +)
        return sum / credits
    }

    var body: some View {
        List {
            summarySection
            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundColor(.orange)
                    Button("重新加载") { Task { await load() } }
                }
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.rows) { row in
                        rowView(row)
                    }
                } header: {
                    HStack {
                        Text(group.id)
                        Spacer()
                        Text("\(group.rows.count) 门")
                    }
                }
            }
        }
        .navigationTitle("成绩")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(isLoading)
            }
        }
        .refreshable { await load() }
        .task { if items.isEmpty { await load() } }
    }

    private var summarySection: some View {
        Section {
            HStack(spacing: 18) {
                metric("\(items.count)", "门课程")
                metric(String(format: "%.1f", creditTotal), "总学分")
                if let gpa = weightedGPA {
                    metric(String(format: "%.2f", gpa), "加权绩点")
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func metric(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.weight(.semibold))
            Text(title).font(.caption).foregroundColor(.secondary)
        }
    }

    private func rowView(_ row: ScoreRecord) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.course).font(.subheadline.weight(.medium))
                HStack(spacing: 6) {
                    if !row.credit.isEmpty { tag(row.credit + " 学分") }
                    if !row.nature.isEmpty { tag(row.nature) }
                    if !row.gpa.isEmpty { tag("绩点 " + row.gpa) }
                }
                if !row.teacher.isEmpty {
                    Text(row.teacher).font(.caption2).foregroundColor(.secondary)
                }
            }
            Spacer()
            Text(row.score.isEmpty ? "—" : row.score)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundColor(scoreColor(row.score))
        }
        .padding(.vertical, 2)
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color(.tertiarySystemFill)))
    }

    private func scoreColor(_ text: String) -> Color {
        guard let value = Double(text) else { return .secondary }
        if value >= 90 { return Theme.palette[2] }
        if value >= 75 { return Theme.palette[0] }
        if value >= 60 { return Theme.palette[4] }
        return Color.red
    }

    private func load() async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            items = try await URPService.shared.fetchScores()
        } catch let error as URPError {
            if case .sessionInvalid = error {
                errorText = "登录状态已失效，请到「我的」重新登录后再试"
            } else {
                errorText = error.localizedDescription
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}
