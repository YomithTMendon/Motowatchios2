import SwiftUI
import CoreBluetooth

struct ContentView: View {
    @StateObject private var ble = BLEManager()
    @State private var rawHex: String = ""
    @State private var type1Text: String = "13"
    @State private var type2Text: String = "03"

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if ble.connectedPeripheral == nil {
                    scanSection
                } else {
                    connectedSection
                }
                Divider()
                logSection
            }
            .navigationTitle("Moto Watch Setup (debug)")
        }
    }

    private var scanSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Discovered peripherals").font(.headline)
                Spacer()
                Button(ble.isScanning ? "Stop scan" : "Scan") {
                    ble.isScanning ? ble.stopScan() : ble.startScan()
                }
            }
            List(ble.discovered, id: \.identifier) { peripheral in
                Button {
                    ble.connect(peripheral)
                } label: {
                    VStack(alignment: .leading) {
                        Text(peripheral.name ?? "(no name)").bold()
                        Text(peripheral.identifier.uuidString).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            .frame(maxHeight: 220)
        }
        .padding()
    }

    private var connectedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Connected: \(ble.connectedPeripheral?.name ?? "watch")").font(.headline)

            if !ble.candidateCharacteristics.isEmpty {
                Picker("Handshake channel", selection: $ble.handshakeCharIndex) {
                    ForEach(ble.candidateCharacteristics.indices, id: \.self) { i in
                        Text(ble.candidateCharacteristics[i].uuid.uuidString.prefix(8) + "…").tag(i)
                    }
                }
                .pickerStyle(.segmented)
                Text("If handshake messages get no response, try a different index here — discovery order may not match the original capture's handle order.")
                    .font(.caption).foregroundColor(.secondary)
            } else {
                Text("Waiting for a custom write+notify characteristic to show up...")
                    .font(.caption).foregroundColor(.secondary)
            }

            HStack {
                Button("1. Device ID request") { ble.sendDeviceIdRequest() }
                Button("2. Key exchange") { ble.sendKeyExchange() }
            }
            .buttonStyle(.borderedProminent)

            HStack {
                TextField("type1 (hex)", text: $type1Text).frame(width: 70)
                TextField("type2 (hex)", text: $type2Text).frame(width: 70)
                Button("Send empty request") {
                    if let t1 = UInt8(type1Text, radix: 16), let t2 = UInt8(type2Text, radix: 16) {
                        ble.sendEmptyRequest(type1: t1, type2: t2)
                    }
                }
            }
            .textFieldStyle(.roundedBorder)

            HStack {
                TextField("raw inner hex, e.g. 00 28 03 00", text: $rawHex)
                Button("Send raw") { ble.sendRawInnerHex(rawHex) }
            }
            .textFieldStyle(.roundedBorder)
        }
        .padding()
    }

    private var logSection: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(ble.log.enumerated()), id: \.offset) { i, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .id(i)
                    }
                }
                .padding(.horizontal)
            }
            .onChange(of: ble.log.count) { _ in
                if let last = ble.log.indices.last {
                    proxy.scrollTo(last, anchor: .bottom)
                }
            }
        }
    }
}

#Preview {
    ContentView()
}
