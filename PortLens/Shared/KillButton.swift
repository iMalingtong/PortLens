import SwiftUI

struct KillButton: View {
    var isRunning = false
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            if isRunning {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image("KillIcon")
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 18, height: 18)
            }
        }
        .buttonStyle(KillButtonStyle())
        .disabled(isRunning)
        .help(Text("Stop process"))
        .accessibilityLabel(Text("Stop process"))
        .accessibilityValue(isRunning ? Text("Busy") : Text(""))
    }
}

private struct KillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = isEnabled && configuration.isPressed
        let red = Color(nsColor: .systemRed)
        let background = pressed ? red : (isEnabled && isHovered ? red.opacity(0.13) : .clear)

        configuration.label
            .frame(width: 28, height: 28)
            .foregroundStyle(isEnabled ? (pressed ? Color.white : red) : Color(nsColor: .disabledControlTextColor))
            .background(background, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
