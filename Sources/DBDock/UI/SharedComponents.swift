import SwiftUI

struct BannerBar: View {
    @Binding var message: String?
    var lineLimit = 2
    var body: some View {
        if let text = message {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill").foregroundStyle(.blue)
                Text(text).font(.callout).lineLimit(lineLimit); Spacer()
                Button { message = nil } label: { Image(systemName: "xmark").font(.caption) }.buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.vertical, 8).background(Color.blue.opacity(0.1))
            Divider()
        }
    }
}

struct CapsuleBadge: View {
    let text: String; var color: Color = .secondary; var bold = false; var monospaced = false; var useQuaternary = false
    var body: some View {
        Text(text).font(monospaced ? .caption2.monospaced() : (bold ? .caption2.bold() : .caption2.weight(.medium)))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(useQuaternary ? AnyShapeStyle(.quaternary) : AnyShapeStyle(color.opacity(0.14)), in: Capsule())
            .foregroundStyle(color)
    }
}

struct StatusDot: View {
    let status: InstanceStatus
    var body: some View { Circle().fill(status.tintColor).frame(width: 8, height: 8).help(status.label) }
}

struct StatusPill: View {
    let status: InstanceStatus
    var body: some View {
        Text(status.label).font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3)
            .background(status.tintColor.opacity(0.15), in: Capsule()).foregroundStyle(status.tintColor)
    }
}

struct MetricCard: View {
    let title: String, value: String, icon: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

extension InstanceStatus {
    var tintColor: Color {
        switch self { case .running: .green; case .starting, .stopping: .orange; case .error: .red; case .stopped: .gray.opacity(0.45) }
    }
}
