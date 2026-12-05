# Database

Aurora PostgreSQL Serverless v2 and RDS Proxy for Healthchecks. The module
uses the network unit's private application subnets and isolated DB subnet
group. Lambda connects through the proxy. ECS workers connect to the writer
endpoint. All PostgreSQL connections require TLS.

Dev has one writer and one day of automated backups. Prod adds a reader in
the second availability zone and retains automated backups for seven days.
Destroy skips the final snapshot. Prod automated backups expire according
to the retention period.

The database output exposes endpoints, security group IDs, and the ARN of
the RDS-managed bootstrap secret.
