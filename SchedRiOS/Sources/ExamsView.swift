import SwiftUI

struct ExamsView: View {
    @State private var items: [ExamRecord] = []
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        List {
            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundColor(.orange)
                    Button("重新加载") { Task { await load() } }
                }
            }
            if !items.isEmpty {
                Section {
                    ForEach(items) { exam in
                        row(exam)
                    }
                } header: {
                    Text("共 \(items.count) 场")
                }
            }
            if items.isEmpty && errorText == nil && !isLoading {
                Section {
                    Text("暂无数据").foregroundColor(.secondary).font(.footnote)
                }
            }
        }
        .navigationTitle("考试安排")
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

    private func row(_ exam: ExamRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(exam.course.isEmpty ? exam.name : exam.course)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !exam.seat.isEmpty {
                    Text(exam.seat)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Theme.palette[0].opacity(0.14)))
                        .foregroundColor(Theme.palette[0])
                }
            }
            if !exam.timeText.isEmpty {
                Label(exam.timeText, systemImage: "clock")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            if !exam.place.isEmpty {
                Label(exam.place, systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            if !exam.name.isEmpty && !exam.course.isEmpty {
                Text(exam.name).font(.caption2).foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private func load() async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            items = try await URPService.shared.fetchExams()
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
