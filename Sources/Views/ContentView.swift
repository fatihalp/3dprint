import SwiftUI

struct ContentView: View {
    @ObservedObject var camera: CameraViewModel
    @ObservedObject var printer: PrinterViewModel
    @ObservedObject var upload: UploadViewModel

    var body: some View {
        HSplitView {
            CameraPane(camera: camera)
                .frame(minWidth: 520, idealWidth: 780, maxWidth: .infinity, maxHeight: .infinity)
            InspectorView(printer: printer, upload: upload)
                .frame(minWidth: 360, idealWidth: 380, maxWidth: 440, maxHeight: .infinity)
        }
        .ignoresSafeArea(.all, edges: .top)
        .sheet(item: $printer.sheet) { sheet in
            switch sheet {
            case .connection: ConnectionSheet(printer: printer)
            case .console: ConsoleSheet(printer: printer)
            }
        }
        .sheet(isPresented: $camera.isManagerPresented) {
            CameraManagerSheet(camera: camera, printerHost: printer.settings.ip)
        }
    }
}
