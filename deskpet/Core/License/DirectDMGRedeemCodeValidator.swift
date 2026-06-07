//
//  DirectDMGRedeemCodeValidator.swift
//  DeskPet
//

import CryptoKit
import Foundation

struct DirectDMGRedeemCodeValidator {
    enum RedeemError: LocalizedError {
        case invalidFormat
        case codeAlreadyUsed
        case codeListUnavailable
        case invalidCode

        var errorDescription: String? {
            switch self {
            case .invalidFormat:
                return "兑换码格式不正确，请输入 6 位兑换码。"
            case .codeAlreadyUsed:
                return "该兑换码已在本机使用过。"
            case .codeListUnavailable:
                return "兑换码文件不可用，请重新安装或联系开发者。"
            case .invalidCode:
                return "兑换码无效，请检查后重新输入。"
            }
        }
    }

    struct Result {
        let normalizedCode: String
        let hash: String
    }

    private struct CodeList: Decodable {
        let version: String
        let pepper: String
        let hashes: [String]
    }

    private static let allowedLetters = Set("ABCDEFGHJKLMNPQRSTUVWXYZ")

    func validate(_ code: String, usedHashes: Set<String>) throws -> Result {
        let normalizedCode = code
            .uppercased()
            .filter { !$0.isWhitespace && $0 != "-" }

        guard isValidFormat(normalizedCode) else {
            throw RedeemError.invalidFormat
        }

        guard let codeList = loadCodeList() else {
            throw RedeemError.codeListUnavailable
        }

        let hash = sha256Hex("\(codeList.version):\(codeList.pepper):\(normalizedCode)")
        guard !usedHashes.contains(hash) else {
            throw RedeemError.codeAlreadyUsed
        }
        guard Set(codeList.hashes).contains(hash) else {
            throw RedeemError.invalidCode
        }

        return Result(normalizedCode: normalizedCode, hash: hash)
    }

    private func isValidFormat(_ code: String) -> Bool {
        guard code.count == 6 else { return false }
        let letters = code.filter { Self.allowedLetters.contains($0) }.count
        let digits = code.filter { $0.isNumber }.count
        return letters == 3 && digits == 3 && letters + digits == 6
    }

    private func loadCodeList() -> CodeList? {
        let candidates = [
            Bundle.main.resourceURL?
                .appendingPathComponent("Resources", isDirectory: true)
                .appendingPathComponent("RedeemCodes", isDirectory: true)
                .appendingPathComponent("dmg_mvp_20260605_hashes.json"),
            Bundle.main.resourceURL?
                .appendingPathComponent("RedeemCodes", isDirectory: true)
                .appendingPathComponent("dmg_mvp_20260605_hashes.json")
        ].compactMap { $0 }

        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let data = try? Data(contentsOf: url) else {
            return nil
        }

        return try? JSONDecoder().decode(CodeList.self, from: data)
    }

    private func sha256Hex(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
