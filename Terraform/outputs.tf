output "domain_controllers" {
  description = "Name and private IP address of each domain controller."
  value       = { for name, dc in local.domain_controllers : name => dc.ip_address }
}
