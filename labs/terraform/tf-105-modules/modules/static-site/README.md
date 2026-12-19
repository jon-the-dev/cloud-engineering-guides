# static-site

Private S3 bucket, CloudFront distribution with Origin Access Control, and the files from `website_dir`.

The module configures no provider. The caller sets the region and `default_tags`.

| Input | Required | Description |
| --- | --- | --- |
| `name_prefix` | yes | Prefix for resource names, for example `myapp-dev` |
| `website_dir` | yes | Directory of files to upload |
| `price_class` | no | CloudFront price class, default `PriceClass_100` |
| `force_destroy` | no | Allow destroying a non-empty bucket, default `false` |

| Output | Description |
| --- | --- |
| `site_url` | HTTPS URL of the site |
| `bucket_name` | Name of the bucket |
| `distribution_id` | CloudFront distribution ID |
