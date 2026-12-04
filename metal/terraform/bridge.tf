# The bridge resource can't carry post-up lines, so NAT for vmbr1 is installed
# as a systemd unit on the Proxmox host
locals {
  vmbr1_cidr     = cidrsubnet(proxmox_network_linux_bridge.vmbr1.address, 0, 0)
  vmbr1_nat_rule = "POSTROUTING -s ${local.vmbr1_cidr} -o vmbr0 -j MASQUERADE"
  vmbr1_nat_unit = <<-EOT
    [Unit]
    Description=NAT for vmbr1 (k3s private network)
    After=network-online.target
    Wants=network-online.target

    [Service]
    Type=oneshot
    RemainAfterExit=yes
    ExecStart=/usr/sbin/sysctl -w net.ipv4.ip_forward=1
    ExecStart=/bin/sh -c 'iptables -t nat -C ${local.vmbr1_nat_rule} 2>/dev/null || iptables -t nat -A ${local.vmbr1_nat_rule}'
    ExecStop=/bin/sh -c 'iptables -t nat -D ${local.vmbr1_nat_rule} 2>/dev/null || true'

    [Install]
    WantedBy=multi-user.target
  EOT
}

resource "proxmox_network_linux_bridge" "vmbr1" {
  node_name = var.proxmox_node
  name      = "vmbr1"
  address   = "10.0.0.1/24"
  comment   = "k3s private network (NAT via vmbr0)"
}

resource "terraform_data" "vmbr1_nat" {
  triggers_replace = [local.vmbr1_nat_unit]

  connection {
    type        = "ssh"
    host        = regex("^https?://([^:/]+)", var.proxmox_endpoint)[0]
    user        = var.proxmox_ssh_user
    agent       = var.proxmox_ssh_private_key_path == null
    private_key = var.proxmox_ssh_private_key_path == null ? null : file(pathexpand(var.proxmox_ssh_private_key_path))
  }

  provisioner "file" {
    content     = local.vmbr1_nat_unit
    destination = "/etc/systemd/system/vmbr1-nat.service"
  }

  provisioner "remote-exec" {
    inline = [
      # Drop a hand-added rule without --random-fully, if present.
      "iptables -t nat -D POSTROUTING -s ${local.vmbr1_cidr} -o vmbr0 -j MASQUERADE 2>/dev/null || true",
      "systemctl daemon-reload",
      "systemctl enable vmbr1-nat.service",
      "systemctl restart vmbr1-nat.service",
    ]
  }

  depends_on = [proxmox_network_linux_bridge.vmbr1]
}
