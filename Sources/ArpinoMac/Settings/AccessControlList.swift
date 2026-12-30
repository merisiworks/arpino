import Darwin.membership
import Foundation

/// The list of extra rights that a file can have. `ls -le` shows it, and `chmod +a` changes it.
enum AccessControlList {
    /// The list of an open file. Nil without one.
    static func data(of descriptor: Int32) -> Data? {
        guard let list = acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) else { return nil }
        defer { acl_free(UnsafeMutableRawPointer(list)) }
        var data = Data(count: acl_size(list))
        let size = data.withUnsafeMutableBytes { acl_copy_ext_native($0.baseAddress, list, $0.count) }
        return data.prefix(max(size, 0))
    }

    /// Gives an open file exactly this list, or none. False if that is not possible.
    static func set(_ data: Data?, on descriptor: Int32) -> Bool {
        // This is nearly always so, and some disks have no lists.
        if data == self.data(of: descriptor) { return true }
        guard let list = data.map({ $0.withUnsafeBytes { acl_copy_int_native($0.baseAddress) } }) ?? acl_init(1)
        else { return false }
        defer { acl_free(UnsafeMutableRawPointer(list)) }
        return acl_set_fd_np(descriptor, list, ACL_TYPE_EXTENDED) == 0 && data == self.data(of: descriptor)
    }

    /// Whether the list of an open file lets anybody else than this person write, or give out the right to write.
    static func letsOthersWrite(_ descriptor: Int32) -> Bool {
        // Nearly no file has a list.
        guard let list = acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) else { return false }
        defer { acl_free(UnsafeMutableRawPointer(list)) }
        var entry: acl_entry_t?, position = ACL_FIRST_ENTRY.rawValue
        while acl_get_entry(list, position, &entry) == 0, let entry {
            if letsOthersWrite(entry) { return true }
            position = ACL_NEXT_ENTRY.rawValue
        }
        return false
    }

    /// A folder can give each new file a list. If this one lets others write, the file gets none. False if that is not
    /// possible.
    static func keepOthersFromWriting(_ descriptor: Int32) -> Bool {
        !letsOthersWrite(descriptor) || set(nil, on: descriptor)
    }

    private static func letsOthersWrite(_ entry: acl_entry_t) -> Bool {
        var kind = ACL_UNDEFINED_TAG, rights: acl_permset_t?
        guard acl_get_tag_type(entry, &kind) == 0, acl_get_permset(entry, &rights) == 0, let rights else { return true }
        let toWrite = [ACL_WRITE_DATA, ACL_APPEND_DATA, ACL_WRITE_SECURITY, ACL_CHANGE_OWNER]
        guard kind == ACL_EXTENDED_ALLOW, toWrite.contains(where: { acl_get_perm_np(rights, $0) == 1 })
        else { return false }
        var own = UUID().uuid
        guard let who = acl_get_qualifier(entry) else { return true }
        defer { acl_free(who) }
        return mbr_uid_to_uuid(geteuid(), &own) != 0 || memcmp(who, &own, MemoryLayout.size(ofValue: own)) != 0
    }
}
