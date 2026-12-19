# Copy to lab.auto.pkrvars.hcl and fill in your own values.
# Leave the placeholders for any cloud you aren't building on.

# az account show --query id --output tsv
azure_subscription_id  = "00000000-0000-0000-0000-000000000000"
azure_resource_group   = "rg-pkr-102"
azure_gallery_name     = "gal_pkr_102"
azure_image_definition = "nginx-ubuntu-2404"

# gcloud config get-value project
gcp_project_id = "your-project-id"
