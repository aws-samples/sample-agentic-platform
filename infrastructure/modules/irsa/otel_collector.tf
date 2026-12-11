# IRSA for OpenTelemetry Collector - Observability data shipping
#
# The collectors in k8s/helm/charts/otel run as the "otel-collector-sa" service
# account in the "observability" namespace (see modules/kubernetes/otel-collectors.tf)
# and export to X-Ray (awsxray), CloudWatch Logs (awscloudwatchlogs), and
# CloudWatch metrics through embedded metric format logs (awsemf).

locals {
  otel_collector_namespace       = "observability"
  otel_collector_service_account = "otel-collector-sa"
  otel_log_group_arn_prefix      = "arn:aws:logs:${data.aws_region.current.id}:${data.aws_caller_identity.current.account_id}:log-group:/aws/containerinsights/${var.cluster_name}"
}

resource "aws_iam_policy" "otel_opensearch_policy" {
  name        = "${var.name_prefix}otel-opensearch-policy"
  description = "Policy to allow OpenTelemetry collector to access OpenSearch"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "es:ESHttpPost",
          "es:ESHttpPut",
          "es:ESHttpGet"
        ]
        Resource = var.opensearch_domain_arn != null ? "${var.opensearch_domain_arn}/*" : "*"
      }
    ]
  })

  tags = var.common_tags
}

# Permissions for the awsxray, awscloudwatchlogs, and awsemf exporters.
resource "aws_iam_policy" "otel_exporters_policy" {
  name        = "${var.name_prefix}otel-exporters-policy"
  description = "Policy to allow OpenTelemetry collector to export traces to X-Ray and logs and metrics to CloudWatch"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "XRayExport"
        Effect = "Allow"
        Action = [ # nosemgrep: no-iam-resource-exposure
          "xray:PutTraceSegments",
          "xray:PutTelemetryRecords",
          "xray:GetSamplingRules",
          "xray:GetSamplingTargets",
          "xray:GetSamplingStatisticSummaries"
        ]
        # X-Ray write and sampling actions do not support resource-level permissions.
        Resource = "*"
      },
      {
        Sid    = "CloudWatchLogsExport"
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogStreams"
        ]
        Resource = [
          "${local.otel_log_group_arn_prefix}/*",
          "${local.otel_log_group_arn_prefix}/*:log-stream:*"
        ]
      },
      {
        Sid    = "CloudWatchLogsDescribe"
        Effect = "Allow"
        Action = [ # nosemgrep: no-iam-resource-exposure
          "logs:DescribeLogGroups"
        ]
        # DescribeLogGroups does not support resource-level permissions.
        Resource = "*"
      }
    ]
  })

  tags = var.common_tags
}

resource "aws_iam_role" "otel_collector_role" {
  name = "${var.name_prefix}otel-collector-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/${replace(var.cluster_oidc_issuer_url, "https://", "")}"
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${replace(var.cluster_oidc_issuer_url, "https://", "")}:sub" : "system:serviceaccount:${local.otel_collector_namespace}:${local.otel_collector_service_account}",
            "${replace(var.cluster_oidc_issuer_url, "https://", "")}:aud" : "sts.amazonaws.com"
          }
        }
      }
    ]
  })

  tags = var.common_tags
}

resource "aws_iam_role_policy_attachment" "otel_opensearch_attachment" {
  policy_arn = aws_iam_policy.otel_opensearch_policy.arn
  role       = aws_iam_role.otel_collector_role.name
}

resource "aws_iam_role_policy_attachment" "otel_exporters_attachment" {
  policy_arn = aws_iam_policy.otel_exporters_policy.arn
  role       = aws_iam_role.otel_collector_role.name
}
