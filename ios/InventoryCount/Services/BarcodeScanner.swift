//  BarcodeScanner.swift
//  Live QR / UPC / EAN scanning with VisionKit's DataScannerViewController (camera only;
//  on the Simulator use Photo mode, which runs Vision on a picked image).
//
//  Asks for camera access when the scanner opens. DataScannerViewController.isAvailable is false
//  until the user allows the camera, so it cannot decide whether to offer scanning: on a fresh
//  install that hid every scan button and the camera was never asked for.

import SwiftUI
import VisionKit
import AVFoundation

struct BarcodeScannerView: View {
    let onScan: (ScannedCode) -> Void

    /// This device can scan live (a camera and a recent enough chip). Camera access is asked for
    /// when the scanner opens.
    static var isSupported: Bool { DataScannerViewController.isSupported }

    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        Group {
            switch access {
            case .authorized where DataScannerViewController.isAvailable:
                DataScannerRepresentable(onScan: onScan)
            case .notDetermined:
                Color.black.task {
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                    access = AVCaptureDevice.authorizationStatus(for: .video)
                }
            default:
                ContentUnavailableCompat(
                    title: "Camera is off for Tally", systemImage: "camera.badge.ellipsis",
                    message: access == .authorized
                        ? "The camera is restricted on this phone."
                        : "Turn it on in Settings → Tally → Camera, then scan again.")
            }
        }
    }
}

private struct DataScannerRepresentable: UIViewControllerRepresentable {
    let onScan: (ScannedCode) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr, .upce, .ean13, .ean8, .itf14, .code128])],
            qualityLevel: .balanced, recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: true,
            isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }
    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onScan: (ScannedCode) -> Void
        init(onScan: @escaping (ScannedCode) -> Void) { self.onScan = onScan }
        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in added {
                if case .barcode(let b) = item, let v = b.payloadStringValue,
                   let code = CaseCode.scanned(symbology: b.observation.symbology, payload: v) {
                    onScan(code)
                }
            }
        }
    }
}
