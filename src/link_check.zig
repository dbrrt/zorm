const zorm = @import("zorm");

export fn zorm_link_check() usize {
    return zorm.version.len;
}
