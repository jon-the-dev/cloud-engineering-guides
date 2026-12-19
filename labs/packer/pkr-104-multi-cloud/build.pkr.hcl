build {
  sources = [
    "source.amazon-ebs.web",
    "source.azure-arm.web",
    "source.googlecompute.web",
  ]

  provisioner "shell" {
    environment_vars = ["BUILD_SOURCE=${source.type}"]
    script           = "scripts/install-nginx.sh"
  }

  # Smoke test. A source whose image can't serve the page produces no image.
  provisioner "shell" {
    script = "scripts/smoke-test.sh"
  }

  # Azure only: remove the build user and machine identity so the image is
  # generalized. This has to be the last provisioner.
  provisioner "shell" {
    only            = ["azure-arm.web"]
    execute_command = "chmod +x {{ .Path }}; {{ .Vars }} sudo -E sh '{{ .Path }}'"
    inline_shebang  = "/bin/sh -x"
    inline = [
      "/usr/sbin/waagent -force -deprovision+user && export HISTSIZE=0 && sync",
    ]
  }

  post-processor "manifest" {
    output     = "packer-manifest.json"
    strip_path = true
    custom_data = {
      cloud = source.type
    }
  }
}
