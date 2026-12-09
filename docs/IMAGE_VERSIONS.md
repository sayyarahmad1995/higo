# Image version policy

The unified development stack and application Dockerfiles pin the image digests observed in successful Core fresh-provisioning and Admin Docker smoke CI on December 9, 2026. Tags remain for readability. Pinning is not a security update or a guarantee of byte-identical application builds. Alpine package installation and other build inputs still require review. Do not assume these pins are suitable for every CPU architecture or for production; validate on the target platform. Refresh image digests deliberately after security review, rebuild and retest. Keep the two independent Nginx services.

- `golang:1.26-alpine@sha256:7092ef53ed1c692a612acc4547cd4f7779deff8936f5e12bd0da12e61fc06b95`
- `alpine:3.21@sha256:bc21487101ae47172509130ee1092cc273a831968d64b617776d1f69c81e42ab`
- `alpine:3.22@sha256:49340b346798875b5592e5d420241f2f9cfba5f47e62ebb1446a1b34734e898f`
- `nginx:1.27-alpine@sha256:65645c7bb6a0661892a8b03b89d0743208a18dd2f3f17a54ef4b76fb8e2f2a10`
- `node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb`
- `postgis/postgis:17-3.5@sha256:01a6a70e41e6c4467c8f55f6063555ed72db2d6662cd0d571040d42eadaeb6f6`
