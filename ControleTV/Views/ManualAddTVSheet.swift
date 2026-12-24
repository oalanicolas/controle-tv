import SwiftUI

struct ManualAddTVSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (String, String, TVBrand, String?) -> Void

    @State private var ipAddress: String = ""
    @State private var brand: TVBrand = .samsung
    @State private var customName: String = ""
    @State private var macAddress: String = ""

    private var isIPValid: Bool {
        LocalNetworkTLSDelegate.isPrivateLANIPv4(ipAddress.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Marca", selection: $brand) {
                        ForEach(TVBrand.allCases) { item in
                            Text(item.systemName).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                }

                Section("Conexão") {
                    TextField("Endereço IP (ex: 192.168.1.42)", text: $ipAddress)
                        .keyboardType(.decimalPad)
                        .autocorrectionDisabled()
                    TextField("Nome da TV (opcional, ex: Sala)", text: $customName)
                }

                Section {
                    TextField("MAC (opcional, ex: AA:BB:CC:11:22:33)", text: $macAddress)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                } header: {
                    Text("Wake-on-LAN")
                } footer: {
                    Text("O endereço MAC permite ligar a TV pelo Wi-Fi quando ela estiver em standby.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(RemoteTheme.background)
            .navigationTitle("Adicionar TV por IP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar") {
                        Haptics.medium()
                        onSave(customName, ipAddress, brand, macAddress)
                        dismiss()
                    }
                    .disabled(!isIPValid)
                    .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
