import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  async headers() {
    const publicAssetCache = [{
      key: "Cache-Control",
      value: "public, max-age=3600, stale-while-revalidate=86400",
    }];
    return [
      { source: "/images/:path*", headers: publicAssetCache },
      { source: "/prototype/:path*", headers: publicAssetCache },
      { source: "/:file.svg", headers: publicAssetCache },
    ];
  },
};

export default nextConfig;
