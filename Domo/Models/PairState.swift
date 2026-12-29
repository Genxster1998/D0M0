//
//  PairState.swift
//  Domo
//

import Foundation

public enum PairState: String, Codable, Sendable {
    case notPaired
    case requested
    case requestedByPeer
    case paired
}
