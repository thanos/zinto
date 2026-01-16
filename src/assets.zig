const embed = @import("zinto_assets_embed");

pub const Asset = embed.Asset;
pub const normalizeAssetPath = embed.normalizeAssetPath;
pub const resolve = embed.resolve;
pub const serve = embed.serve;

pub const files = if (@hasDecl(embed, "files")) embed.files else [_]Asset{};
