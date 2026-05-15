//
//  UTType+DeskPet.swift
//  DeskPet
//

import UniformTypeIdentifiers

extension UTType {
    static let webM = UTType(filenameExtension: "webm") ?? UTType("org.webmproject.webm")!
    static let mp4 = UTType(filenameExtension: "mp4") ?? .mpeg4Movie
    static let mp3 = UTType(filenameExtension: "mp3") ?? UTType("public.mp3")!
    static let wav = UTType(filenameExtension: "wav") ?? UTType("com.microsoft.waveform-audio")!
}
