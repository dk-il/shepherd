import ShepherdCore
import SwiftUI

struct SavedFilterEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var filter: SavedPullRequestFilter
    @State private var repository: String
    @State private var author: String
    @State private var titleContains: String
    @State private var query: String

    private let title: String
    let onSave: (SavedPullRequestFilter) -> Void

    init(filter: SavedPullRequestFilter, onSave: @escaping (SavedPullRequestFilter) -> Void) {
        title = filter.name.isEmpty ? String(localized: "Add PR filter") : String(localized: "Edit PR filter")
        self.onSave = onSave
        _filter = State(initialValue: filter)
        _repository = State(initialValue: filter.repository?.fullName ?? "")
        _author = State(initialValue: filter.author ?? "")
        _titleContains = State(initialValue: filter.titleContains ?? "")
        _query = State(initialValue: filter.query ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(Theme.type(.title3, weight: .semibold))
                .foregroundStyle(Theme.textStrong)
                .accessibilityAddTraits(.isHeader)
            criteria
            querySection
            footer
        }
        .padding(20)
        .frame(width: 480)
        .background(Theme.panel)
    }

    private var criteria: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            criterion(String(localized: "Name")) { label in
                TextField(label, text: $filter.name, prompt: Text(verbatim: ""))
                    .accessibilityLabel(Text(label))
                    .writingToolsBehavior(.limited)
            }
            criterion(String(localized: "Scope")) { label in
                Picker(label, selection: $filter.scope) {
                    Text("All pull requests").tag(nil as SmartView?)
                    ForEach(SmartView.allCases) { view in
                        Text(view.title).tag(Optional(view))
                    }
                }
            }
            criterion(String(localized: "Repository")) { label in
                VStack(alignment: .leading, spacing: 4) {
                    TextField(label, text: $repository, prompt: Text("owner/repository"))
                        .accessibilityLabel(Text(label))
                        .writingToolsBehavior(.disabled)
                    if !validRepository {
                        warning(String(localized: "Enter a repository as owner/repository or paste its GitHub URL."))
                    }
                }
            }
            criterion(String(localized: "Author")) { label in
                TextField(label, text: $author, prompt: Text("GitHub username"))
                    .accessibilityLabel(Text(label))
                    .writingToolsBehavior(.disabled)
            }
            criterion(String(localized: "Title contains")) { label in
                TextField(label, text: $titleContains, prompt: Text(verbatim: ""))
                    .accessibilityLabel(Text(label))
            }
            criterion(String(localized: "Checks")) { label in
                Picker(label, selection: $filter.checks) {
                    Text("Any").tag(nil as CheckRollup.State?)
                    ForEach(CheckRollup.State.allCases, id: \.self) { state in
                        Text(CheckDotView.spokenState(state)).tag(Optional(state))
                    }
                }
            }
            criterion(String(localized: "Draft status")) { label in
                Picker(label, selection: $filter.isDraft) {
                    Text("Any").tag(nil as Bool?)
                    Text("Draft").tag(Optional(true))
                    Text("Ready for review").tag(Optional(false))
                }
            }
        }
        .textFieldStyle(.roundedBorder)
        .pickerStyle(.menu)
        .labelsHidden()
    }

    private func criterion<Control: View>(
        _ label: String,
        @ViewBuilder control: (String) -> Control
    ) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label)
                .font(Theme.type(.callout))
                .foregroundStyle(Theme.textStrong)
                .accessibilityHidden(true)
            control(label)
        }
    }

    private var querySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("GitHub query")
                .font(Theme.type(.callout, weight: .semibold))
                .foregroundStyle(Theme.textStrong)
                .accessibilityHidden(true)
            TextField(
                "GitHub query",
                text: $query,
                prompt: Text(verbatim: "draft:false -label:dependencies"),
                axis: .vertical
            )
            .accessibilityLabel(Text("GitHub query"))
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .lineLimit(2...4)
            .font(Theme.mono(.callout))
            .writingToolsBehavior(.disabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(Theme.control, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .help(String(localized: "Filter synced pull requests with is:pr, is:open, draft:true, draft:false, label:, and -label:."))
            if !validQuery {
                warning(String(localized: "Use is:pr, is:open, draft:true, draft:false, label:, or -label:."))
            }
            SettingsNote(String(localized: "Optional. Combines with the fields above."))
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Spacer()
            Button("Cancel") { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button("Save", action: save)
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(trimmed(filter.name).isEmpty || !validRepository || !validQuery)
        }
    }

    private func warning(_ message: String) -> some View {
        Text(message)
            .font(Theme.type(.caption))
            .foregroundStyle(Theme.pending)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var validQuery: Bool {
        SavedPullRequestQuery(query) != nil
    }

    private var validRepository: Bool {
        trimmed(repository).isEmpty || RepoRef.parse(userInput: repository) != nil
    }

    private func save() {
        var updated = filter
        updated.name = trimmed(filter.name)
        updated.repository = RepoRef.parse(userInput: repository)
        let login = trimmed(author)
        updated.author = nonempty(login.hasPrefix("@") ? String(login.dropFirst()) : login)
        updated.titleContains = nonempty(titleContains)
        updated.query = nonempty(query)
        onSave(updated)
        dismiss()
    }

    private func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func nonempty(_ value: String) -> String? {
        let value = trimmed(value)
        return value.isEmpty ? nil : value
    }
}
