import SwiftUI

struct NumberPadSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onKey: (RemoteKey) -> Void

    private let rows: [[(String, RemoteKey)]] = [
        [("1", .num1), ("2", .num2), ("3", .num3)],
        [("4", .num4), ("5", .num5), ("6", .num6)],
        [("7", .num7), ("8", .num8), ("9", .num9)],
        [("Info", .info), ("0", .num0), ("Menu", .menu)]
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                ForEach(0..<rows.count, id: \.self) { r in
                    HStack(spacing: 12) {
                        ForEach(rows[r], id: \.0) { label, key in
                            Button {
                                onKey(key)
                            } label: {
                                Text(label)
                                    .font(.system(size: label.count == 1 ? 22 : 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(RemoteTheme.inkPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 56)
                            }
                            .buttonStyle(TactileButtonStyle(cornerRadius: 16))
                        }
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        onKey(.stop)
                    } label: {
                        Label("Parar", systemImage: "stop.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 14))

                    Button {
                        onKey(.exit)
                    } label: {
                        Label("Sair", systemImage: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 14))
                }
                .padding(.top, 4)
            }
            .padding(20)
            .background(RemoteTheme.background)
            .navigationTitle("Teclado Numérico")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .presentationDetents([.fraction(0.50)])
        .preferredColorScheme(.dark)
    }
}

struct InputPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let inputs: [TVInputSource]
    let onSelect: (TVInputSource) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if inputs.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(RemoteTheme.inkSecondary)
                        Text("Carregando entradas da TV...")
                            .font(.system(size: 14))
                            .foregroundStyle(RemoteTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(inputs) { input in
                        Button {
                            onSelect(input)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "cable.connector.horizontal")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(input.connected ? RemoteTheme.inkPrimary : RemoteTheme.inkTertiary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(input.label)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(RemoteTheme.inkPrimary)
                                    Text(input.connected ? "Conectado" : "Sem sinal")
                                        .font(.system(size: 12))
                                        .foregroundStyle(input.connected ? Color(red: 0.22, green: 0.84, blue: 0.48) : RemoteTheme.inkTertiary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(RemoteTheme.inkTertiary)
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(RemoteTheme.surface)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(RemoteTheme.background)
            .navigationTitle("Entradas (HDMI)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .preferredColorScheme(.dark)
    }
}

struct EditTVSheet: View {
    @Environment(\.dismiss) private var dismiss
    let device: TVDevice
    let onSave: (UUID, String, String, TVBrand, String?) -> Void

    @State private var name: String
    @State private var ipAddress: String
    @State private var brand: TVBrand
    @State private var macAddress: String

    init(device: TVDevice, onSave: @escaping (UUID, String, String, TVBrand, String?) -> Void) {
        self.device = device
        self.onSave = onSave
        _name = State(initialValue: device.name)
        _ipAddress = State(initialValue: device.ipAddress)
        _brand = State(initialValue: device.brand)
        _macAddress = State(initialValue: device.macAddress ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Identificação") {
                    TextField("Nome da TV", text: $name)
                    Picker("Marca", selection: $brand) {
                        ForEach(TVBrand.allCases) { item in
                            Text(item.systemName).tag(item)
                        }
                    }
                }
                Section("Rede") {
                    TextField("Endereço IP", text: $ipAddress)
                        .keyboardType(.decimalPad)
                    TextField("Endereço MAC (Wake-on-LAN)", text: $macAddress)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
            }
            .scrollContentBackground(.hidden)
            .background(RemoteTheme.background)
            .navigationTitle("Editar TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar") {
                        Haptics.medium()
                        onSave(device.id, name, ipAddress, brand, macAddress)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
