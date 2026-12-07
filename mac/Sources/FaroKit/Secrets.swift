import Foundation
import Security

public struct SecretMeta: Codable, Equatable {
    public var name: String
    public var created: Date
    public var expires: Date
    public var reason: String?
}

/// Secretos guardados en el Llavero de macOS (equivale a DPAPI en Windows).
/// El valor vive solo en el Llavero; el fichero .json de al lado solo guarda metadatos (nombre, caducidad, motivo).
/// Nunca se escriben en claro en disco.
public enum SecretStore {
    static let service = "faro.secret.v1"
    static let nameRx = try! NSRegularExpression(pattern: "^[A-Za-z0-9_.-]{1,64}$")

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public static func validate(_ name: String?) throws {
        guard let name, nameRx.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil else {
            throw FaroError("nombre de secreto inválido (usa letras, números, _ . -; máx. 64)", code: 2)
        }
    }

    static func metaURL(_ name: String) -> URL { FaroPaths.secrets.appendingPathComponent(name + ".json") }

    // MARK: Llavero

    static func keychainQuery(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: name]
    }

    static func keychainWrite(_ name: String, _ value: Data) throws {
        SecItemDelete(keychainQuery(name) as CFDictionary)
        var add = keychainQuery(name)
        add[kSecValueData as String] = value
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw FaroError("Llavero: error \(status)") }
    }

    static func keychainRead(_ name: String) throws -> Data? {
        var q = keychainQuery(name)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = out as? Data else {
            throw FaroError("no pude leer el Llavero (¿denegaste el acceso a faro?): \(status)", code: 4)
        }
        return data
    }

    /// Comprueba que existe el valor sin leerlo (no pide permiso de acceso al contenido).
    static func keychainExists(_ name: String) -> Bool {
        var q = keychainQuery(name)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func keychainDelete(_ name: String) -> Bool {
        SecItemDelete(keychainQuery(name) as CFDictionary) == errSecSuccess
    }

    // MARK: API

    public static func save(name: String, value: String, ttlMinutes: Int, reason: String?) throws -> SecretMeta {
        try validate(name)
        try keychainWrite(name, Data(value.utf8))
        let minutes = ttlMinutes > 0 ? ttlMinutes : 60
        let meta = SecretMeta(name: name, created: Date(),
                              expires: Date().addingTimeInterval(TimeInterval(minutes * 60)), reason: reason)
        let url = metaURL(name)
        try encoder.encode(meta).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return meta
    }

    public static func meta(_ name: String) throws -> SecretMeta? {
        try validate(name)
        guard let data = try? Data(contentsOf: metaURL(name)),
              let meta = try? decoder.decode(SecretMeta.self, from: data),
              keychainExists(name) else { return nil }
        return meta
    }

    /// Devuelve el valor si existe y no ha caducado. Si caducó, lo borra.
    public static func load(_ name: String) throws -> String? {
        guard let meta = try meta(name) else { return nil }
        if meta.expires < Date() { delete(name); return nil }
        guard let data = try keychainRead(name) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    @discardableResult
    public static func delete(_ name: String) -> Bool {
        let hadMeta = FileManager.default.fileExists(atPath: metaURL(name).path)
        let hadItem = keychainDelete(name)
        try? FileManager.default.removeItem(at: metaURL(name))
        return hadMeta || hadItem
    }

    public static func list() -> [SecretMeta] {
        let files = (try? FileManager.default.contentsOfDirectory(at: FaroPaths.secrets,
                                                                  includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(SecretMeta.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name < $1.name }
    }

    /// Borra los caducados y los metadatos huérfanos. Devuelve los nombres borrados por caducidad.
    public static func sweepExpired() -> [String] {
        var gone: [String] = []
        for m in list() {
            if m.expires < Date() {
                if delete(m.name) { gone.append(m.name) }
            } else if !keychainExists(m.name) {
                try? FileManager.default.removeItem(at: metaURL(m.name))
            }
        }
        return gone
    }
}
