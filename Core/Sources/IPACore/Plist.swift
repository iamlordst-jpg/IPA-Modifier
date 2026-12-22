import Foundation

public enum Plist {
    public static func read(_ url: URL) throws -> (value: Any, format: PropertyListSerialization.PropertyListFormat) {
        var format = PropertyListSerialization.PropertyListFormat.xml
        let value = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), options: [], format: &format)
        return (value, format)
    }

    public static func dictionary(_ url: URL) throws -> [String: Any] {
        guard let dictionary = try read(url).value as? [String: Any] else {
            throw IPAError("\(url.lastPathComponent) is not a dictionary.")
        }
        return dictionary
    }

    public static func write(_ value: Any, to url: URL,
                             format: PropertyListSerialization.PropertyListFormat = .binary) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: value,
                                                      format: format == .openStep ? .xml : format, options: 0)
        try data.write(to: url, options: .atomic)
    }

    public static func xml(_ value: Any) throws -> String {
        String(decoding: try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0), as: UTF8.self)
    }

    public static func parse(_ text: String) throws -> Any {
        try PropertyListSerialization.propertyList(from: Data(text.utf8), options: [], format: nil)
    }
}
