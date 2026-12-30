import Foundation

/// 代码片段可保存的目标格式。
public enum CodeFileFormat: String, CaseIterable {
    case plainText
    case swift
    case python
    case javascript
    case typescript
    case json
    case html
    case css
    case markdown
    case shell
    case sql

    public var ext: String {
        switch self {
        case .plainText: return "txt"
        case .swift: return "swift"
        case .python: return "py"
        case .javascript: return "js"
        case .typescript: return "ts"
        case .json: return "json"
        case .html: return "html"
        case .css: return "css"
        case .markdown: return "md"
        case .shell: return "sh"
        case .sql: return "sql"
        }
    }

    public var menuTitle: String {
        switch self {
        case .plainText: return "纯文本 (.txt)"
        case .swift: return "Swift (.swift)"
        case .python: return "Python (.py)"
        case .javascript: return "JavaScript (.js)"
        case .typescript: return "TypeScript (.ts)"
        case .json: return "JSON (.json)"
        case .html: return "HTML (.html)"
        case .css: return "CSS (.css)"
        case .markdown: return "Markdown (.md)"
        case .shell: return "Shell (.sh)"
        case .sql: return "SQL (.sql)"
        }
    }

    public var defaultFileName: String {
        "snippet.\(ext)"
    }

    /// 根据代码内容猜测一个合适的格式；用户仍可在保存面板中更改。
    public static func detect(from code: String) -> CodeFileFormat {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard !trimmed.isEmpty else { return .plainText }

        if (lower.hasPrefix("{") && lower.hasSuffix("}")) ||
            (lower.hasPrefix("[") && lower.hasSuffix("]")) {
            if let data = trimmed.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return .json
            }
        }
        if lower.contains("<!doctype html") || lower.contains("<html") ||
            (lower.contains("<body") && lower.contains("</")) {
            return .html
        }
        if lower.contains("```") || lower.hasPrefix("# ") || lower.contains("\n## ") {
            return .markdown
        }
        if lower.hasPrefix("#!/bin/bash") || lower.hasPrefix("#!/bin/sh") ||
            lower.hasPrefix("#!/bin/zsh") || lower.hasPrefix("#!/usr/bin/env bash") {
            return .shell
        }
        if lower.hasPrefix("#!/usr/bin/env python") || lower.hasPrefix("#!/usr/bin/python") ||
            (lower.contains("def ") && lower.contains(":\n")) ||
            (lower.contains("import ") && lower.contains(":\n")) {
            return .python
        }
        if lower.hasPrefix("select ") || lower.hasPrefix("insert into ") ||
            lower.hasPrefix("update ") || lower.hasPrefix("delete from ") ||
            lower.hasPrefix("create table ") {
            return .sql
        }
        if lower.contains("import swiftui") || lower.contains("import foundation") ||
            lower.contains("import uikit") || lower.contains("identifiable") ||
            lower.contains("uuid()") || lower.contains("var body: some view") {
            return .swift
        }
        if lower.contains("interface ") || lower.contains(": string") ||
            lower.contains(": number") || lower.contains(": boolean") ||
            lower.hasPrefix("type ") {
            return .typescript
        }
        if lower.contains("function ") || lower.contains("=>") ||
            lower.contains("console.log") || lower.contains("const ") ||
            lower.contains("let ") || lower.contains("var ") {
            return .javascript
        }
        if lower.contains("{") && lower.contains(":") && lower.contains(";") &&
            (lower.contains("color:") || lower.contains("margin:") ||
             lower.contains("padding:") || lower.contains("display:") ||
             lower.contains("font-")) {
            return .css
        }
        return .plainText
    }
}
