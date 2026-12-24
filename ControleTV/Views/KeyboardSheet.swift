import SwiftUI

/// Keyboard sheet that types on the TV live, mirroring what Alan types on the iPhone.
struct KeyboardSheet: View {
    @ObservedObject var viewModel: RemoteViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var text: String = ""
    @State private var revealPassword = false
    @FocusState private var isFocused: Bool

    private var context: KeyboardContext { viewModel.keyboardContext }
    private var field: TVTextFieldKind { context.field }
    private var isSecure: Bool { field == .password && !revealPassword }

    var body: some View {
        VStack(spacing: 14) {
            header

            HStack(spacing: 10) {
                Image(systemName: iconName)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(RemoteTheme.inkSecondary)
                    .frame(width: 20)

                fieldView

                if field == .password {
                    Button {
                        revealPassword.toggle()
                        isFocused = true
                    } label: {
                        Image(systemName: revealPassword ? "eye.slash" : "eye")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(RemoteTheme.inkSecondary)
                    }
                    .accessibilityLabel(revealPassword ? "Ocultar senha" : "Mostrar senha")
                } else if !text.isEmpty {
                    Button {
                        text = ""
                        isFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(RemoteTheme.inkTertiary)
                    }
                    .accessibilityLabel("Limpar")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(white: 0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(isFocused ? Color.white.opacity(0.22) : RemoteTheme.subtleRim, lineWidth: 1)
                    )
            )

            HStack(spacing: 10) {
                Button {
                    deleteLast()
                } label: {
                    Label("Apagar", systemImage: "delete.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 14))

                Button {
                    submit()
                } label: {
                    Label("Enviar", systemImage: "return")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.9))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.white.opacity(0.94))
                        )
                }
                .buttonStyle(.plain)
            }

            Text(footerText)
                .font(.system(size: 12))
                .foregroundStyle(RemoteTheme.inkTertiary)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(212)])
        .presentationDragIndicator(.visible)
        .presentationBackground(RemoteTheme.surface)
        .presentationCornerRadius(28)
        .preferredColorScheme(.dark)
        .onAppear {
            text = context.initialText
            focusSoon()
        }
        .onChange(of: context.syncID) { _, _ in
            // The TV told us what the field holds (for example right after it opened).
            if text != context.initialText { text = context.initialText }
        }
        .onChange(of: text) { _, newValue in
            viewModel.keyboardTextChanged(newValue)
        }
        .onDisappear {
            viewModel.keyboardSheetDidClose()
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                Text(context.tvName)
                    .font(.system(size: 12))
                    .foregroundStyle(RemoteTheme.inkSecondary)
            }
            Spacer()
            Button {
                viewModel.closeKeyboardSheet()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(RemoteTheme.inkSecondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.10)))
            }
            .accessibilityLabel("Fechar")
        }
    }

    @ViewBuilder
    private var fieldView: some View {
        Group {
            if isSecure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text)
            }
        }
        .font(.system(size: 17))
        .foregroundStyle(RemoteTheme.inkPrimary)
        .textFieldStyle(.plain)
        .focused($isFocused)
        .keyboardType(keyboardType)
        .textContentType(contentType)
        .textInputAutocapitalization(field == .text ? .sentences : .never)
        .autocorrectionDisabled(field != .text)
        .submitLabel(submitLabel)
        .onSubmit { submit() }
        .privacySensitive(field == .password)
    }

    private var title: String {
        if context.openedByTV {
            switch field {
            case .password: return "Senha na TV"
            case .email: return "E-mail na TV"
            default: return "Digitar na TV"
            }
        }
        return "Teclado"
    }

    private var placeholder: String {
        switch field {
        case .password: return "Senha"
        case .email: return "E-mail"
        case .url: return "Endereço"
        case .number, .phone: return "Números"
        default: return "Buscar ou digitar na TV"
        }
    }

    private var iconName: String {
        switch field {
        case .password: return "lock.fill"
        case .email: return "envelope"
        case .url: return "link"
        default: return context.openedByTV ? "tv" : "magnifyingglass"
        }
    }

    private var footerText: String {
        context.openedByTV
            ? "O que você digita aparece na TV na hora"
            : "Digite aqui e o texto vai direto para a TV"
    }

    private var keyboardType: UIKeyboardType {
        switch field {
        case .email: return .emailAddress
        case .url: return .URL
        case .number: return .numbersAndPunctuation
        case .phone: return .phonePad
        default: return .default
        }
    }

    private var contentType: UITextContentType? {
        switch field {
        case .email: return .username
        case .password: return .password
        case .url: return .URL
        default: return nil
        }
    }

    private var submitLabel: SubmitLabel {
        switch field {
        case .search: return .search
        case .url: return .go
        default: return .send
        }
    }

    private func focusSoon() {
        isFocused = true
        // The sheet is still animating in on the first pass; ask again once it is on screen.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            isFocused = true
        }
    }

    private func deleteLast() {
        if !text.isEmpty {
            text.removeLast()
        } else {
            viewModel.sendTextBackspace()
        }
        isFocused = true
    }

    private func submit() {
        viewModel.submitKeyboardText(text)
    }
}
