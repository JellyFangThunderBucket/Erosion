//
//  ErosionApp.swift
//  Erosion
//
//  Created by lunginspector on 8/14/26.
//

import SwiftUI
import UIKit

let device = UIDevice.current
let fm = FileManager.default

@main
struct ErosionApp: App {
    @StateObject private var mgr = ErosionManager.shared
    private let output = Pipe()

    init() {
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async {
                ChromatikLogStore.shared.recordChunk(data)
            }
        }
        setvbuf(stdout, nil, _IONBF, 0)
        dup2(output.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        print("[*] CHROMATIK \(AppInfo.appVersion)")
        print("[*] \(device.systemName) \(device.systemVersion), \(machineName())")
    }

    var body: some Scene {
        WindowGroup {
            ChromatikWorkspace()
                .environmentObject(mgr)
                .overlay {
                    if mgr.shouldRespring {
                        RespringView()
                            .brightness(-1.0)
                            .ignoresSafeArea()
                    }
                }
        }
    }
}
