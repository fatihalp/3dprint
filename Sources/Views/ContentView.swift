import SwiftUI

@MainActor
final class Navigation: ObservableObject {
    @Published var selectedTab = InspectorTab.status
}

struct ContentView: View {
    @ObservedObject var camera: CameraViewModel
    @ObservedObject var printer: PrinterViewModel
    @ObservedObject var job: PrintJobViewModel
    let test: TestPrintViewModel
    let watch: PrintWatchViewModel
    let remote: RemoteViewModel
    @ObservedObject var navigation: Navigation

    var body: some View {
        HSplitView {
            Group {
                if navigation.selectedTab == .print && job.hasFile {
                    PreviewPane(job: job, slotColor: printer.status.slot(job.slot)?.colorHex ?? "")
                } else {
                    CameraPane(camera: camera)
                }
            }
                .frame(minWidth: 520, idealWidth: 780, maxWidth: .infinity, maxHeight: .infinity)
            InspectorView(printer: printer, job: job, test: test, watch: watch, selectedTab: $navigation.selectedTab)
                .frame(minWidth: 360, idealWidth: 380, maxWidth: 440, maxHeight: .infinity)
        }
        .ignoresSafeArea(.all, edges: .top)
        .sheet(item: $printer.sheet) { sheet in
            switch sheet {
            case .connection: ConnectionSheet(printer: printer)
            case .console: ConsoleSheet(printer: printer)
            case .remote: RemoteSheet(remote: remote, watch: watch, camera: camera)
            }
        }
        .sheet(isPresented: $camera.isManagerPresented) {
            CameraManagerSheet(camera: camera, printerHost: printer.settings.ip)
        }
    }
}
