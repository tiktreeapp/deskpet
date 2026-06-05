//
//  main.swift
//  DeskPet
//

import AppKit

let application = NSApplication.shared
let appDelegate = AppDelegate()

application.appearance = NSAppearance(named: .aqua)
application.delegate = appDelegate
application.setActivationPolicy(.regular)
application.run()
