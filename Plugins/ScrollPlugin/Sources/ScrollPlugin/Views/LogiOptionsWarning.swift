import SwiftUI

/// Logi Options+ remaps buttons on Logitech mice at a lower level than Perch
/// can see, so a button bound in both places does both.
struct LogiOptionsWarning: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Logi Options+ is running", systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            Text("Logi Options+ is also remapping buttons on Logitech mice. For a Logitech mouse, unassign the button in Logi Options+ or leave it unbound here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
