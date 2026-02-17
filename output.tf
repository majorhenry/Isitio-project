output "cluster_id" {
  description = "EKS Cluster ID"
  value       = aws_eks_cluster.devopsshack_cluster.id
}

output "cluster_name" {
  description = "EKS Cluster Name"
  value       = aws_eks_cluster.devopsshack_cluster.name
}

output "cluster_endpoint" {
  description = "EKS Cluster Endpoint"
  value       = aws_eks_cluster.devopsshack_cluster.endpoint
}

output "node_group_id" {
  description = "EKS Node Group ID"
  value       = aws_eks_node_group.devopsshack_nodes.id
}

