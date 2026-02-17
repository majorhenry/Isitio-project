provider "aws" {
  region = "ap-south-1"
}

# ─────────────────────────────────────────────
# VPC
# ─────────────────────────────────────────────
resource "aws_vpc" "devopsshack_vpc" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true   # required for EKS
  enable_dns_hostnames = true   # required for EKS

  tags = {
    Name = "devopsshack-vpc"
  }
}

# ─────────────────────────────────────────────
# Subnets
# ─────────────────────────────────────────────
resource "aws_subnet" "devopsshack_subnet" {
  count = 2

  vpc_id                  = aws_vpc.devopsshack_vpc.id
  cidr_block              = cidrsubnet(aws_vpc.devopsshack_vpc.cidr_block, 8, count.index)
  availability_zone       = element(["ap-south-1a", "ap-south-1b"], count.index)
  map_public_ip_on_launch = true

  tags = {
    Name                                                  = "devopsshack-subnet-${count.index}"
    "kubernetes.io/cluster/devopsshack-cluster"           = "shared"  # required for EKS
    "kubernetes.io/role/elb"                              = "1"       # required for EKS load balancers
  }
}

# ─────────────────────────────────────────────
# Internet Gateway + Route Table
# ─────────────────────────────────────────────
resource "aws_internet_gateway" "devopsshack_igw" {
  vpc_id = aws_vpc.devopsshack_vpc.id

  tags = {
    Name = "devopsshack-igw"
  }
}

resource "aws_route_table" "devopsshack_rt" {
  vpc_id = aws_vpc.devopsshack_vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.devopsshack_igw.id
  }

  tags = {
    Name = "devopsshack-rt"
  }
}

resource "aws_route_table_association" "devopsshack_rta" {
  count          = 2
  subnet_id      = aws_subnet.devopsshack_subnet[count.index].id
  route_table_id = aws_route_table.devopsshack_rt.id
}

# ─────────────────────────────────────────────
# IAM — EKS Cluster Role
# ─────────────────────────────────────────────
resource "aws_iam_role" "devopsshack_cluster_role" {
  name = "devopsshack-cluster-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "eks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "cluster_AmazonEKSClusterPolicy" {
  role       = aws_iam_role.devopsshack_cluster_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

# ─────────────────────────────────────────────
# IAM — EKS Node Group Role
# ─────────────────────────────────────────────
resource "aws_iam_role" "devopsshack_node_role" {
  name = "devopsshack-node-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "node_AmazonEKSWorkerNodePolicy" {
  role       = aws_iam_role.devopsshack_node_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
}

resource "aws_iam_role_policy_attachment" "node_AmazonEKS_CNI_Policy" {
  role       = aws_iam_role.devopsshack_node_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

resource "aws_iam_role_policy_attachment" "node_AmazonEC2ContainerRegistryReadOnly" {
  role       = aws_iam_role.devopsshack_node_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

# ─────────────────────────────────────────────
# IAM — EBS CSI Driver Role (IRSA)
# FIX: The missing IAM role is the root cause of the addon timeout.
# ─────────────────────────────────────────────
data "aws_caller_identity" "current" {}

data "aws_iam_openid_connect_provider" "eks" {
  url = aws_eks_cluster.devopsshack_cluster.identity[0].oidc[0].issuer

  depends_on = [aws_eks_cluster.devopsshack_cluster]
}

resource "aws_iam_role" "ebs_csi_driver_role" {
  name = "devopsshack-ebs-csi-driver-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = data.aws_iam_openid_connect_provider.eks.arn
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${replace(data.aws_iam_openid_connect_provider.eks.url, "https://", "")}:sub" = "system:serviceaccount:kube-system:ebs-csi-controller-sa"
          "${replace(data.aws_iam_openid_connect_provider.eks.url, "https://", "")}:aud" = "sts.amazonaws.com"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ebs_csi_driver_policy" {
  role       = aws_iam_role.ebs_csi_driver_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

# ─────────────────────────────────────────────
# Security Group for EKS
# ─────────────────────────────────────────────
resource "aws_security_group" "devopsshack_sg" {
  name        = "devopsshack-sg"
  description = "Security group for devopsshack EKS cluster"
  vpc_id      = aws_vpc.devopsshack_vpc.id

  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "devopsshack-sg"
  }
}

# ─────────────────────────────────────────────
# EKS Cluster
# ─────────────────────────────────────────────
resource "aws_eks_cluster" "devopsshack_cluster" {
  name     = "devopsshack-cluster"
  role_arn = aws_iam_role.devopsshack_cluster_role.arn
  version  = "1.29"

  vpc_config {
    subnet_ids         = aws_subnet.devopsshack_subnet[*].id
    security_group_ids = [aws_security_group.devopsshack_sg.id]
  }

  depends_on = [
    aws_iam_role_policy_attachment.cluster_AmazonEKSClusterPolicy
  ]

  tags = {
    Name = "devopsshack-cluster"
  }
}

# ─────────────────────────────────────────────
# EKS Node Group
# ─────────────────────────────────────────────
resource "aws_eks_node_group" "devopsshack_nodes" {
  cluster_name    = aws_eks_cluster.devopsshack_cluster.name
  node_group_name = "devopsshack-node-group"
  node_role_arn   = aws_iam_role.devopsshack_node_role.arn
  subnet_ids      = aws_subnet.devopsshack_subnet[*].id

  scaling_config {
    desired_size = 2
    min_size     = 1
    max_size     = 3
  }

  instance_types = ["t3.medium"]

  depends_on = [
    aws_iam_role_policy_attachment.node_AmazonEKSWorkerNodePolicy,
    aws_iam_role_policy_attachment.node_AmazonEKS_CNI_Policy,
    aws_iam_role_policy_attachment.node_AmazonEC2ContainerRegistryReadOnly,
  ]

  tags = {
    Name = "devopsshack-node-group"
  }
}

# ─────────────────────────────────────────────
# EKS Addon — EBS CSI Driver
# FIX: Added service_account_role_arn and explicit depends_on
# ─────────────────────────────────────────────
resource "aws_eks_addon" "ebs_csi_driver" {
  cluster_name             = aws_eks_cluster.devopsshack_cluster.name
  addon_name               = "aws-ebs-csi-driver"
  service_account_role_arn = aws_iam_role.ebs_csi_driver_role.arn  # FIX: was missing

  # FIX: ensure nodes are ready before addon is applied
  depends_on = [
    aws_eks_node_group.devopsshack_nodes,
    aws_iam_role_policy_attachment.ebs_csi_driver_policy,
  ]
}
