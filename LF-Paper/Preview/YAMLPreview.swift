//
//  YAMLPreview.swift
//  LF-Paper
//

import Foundation

/// YAML shown as the same tree JSON gets, through the YAML-to-JSON conversion (keys keep their order).
nonisolated enum YAMLPreview {
    static func tree(from yaml: String) throws(ConversionError) -> JSONTreeNode {
        JSONTreeNode(root: try YAMLConversion.json(fromYAML: yaml))
    }
}
