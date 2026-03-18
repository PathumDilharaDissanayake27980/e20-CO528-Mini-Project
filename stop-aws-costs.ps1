$Profile = "default"
$ConfirmDestructiveActions = $true
function Invoke-Aws { param([string]$Service,[string[]]$Args) aws $Service @Args --profile $Profile }
Write-Host "Fetching regions..." -ForegroundColor Cyan
$regionsText = Invoke-Aws ec2 @("describe-regions", "--query", "Regions[].RegionName", "--output", "text")
$regions = $regionsText -split "\s+" | Where-Object { $_ -ne "" }
foreach ($region in $regions) {
  Write-Host ""; Write-Host "========== REGION: $region ==========" -ForegroundColor Yellow
  Write-Host "Checking NAT Gateways..." -ForegroundColor Cyan
  $natIdsText = Invoke-Aws ec2 @("describe-nat-gateways","--region",$region,"--query","NatGateways[?State!='deleted'].NatGatewayId","--output","text")
  if ($natIdsText) {
    $natIds = $natIdsText -split "\s+" | Where-Object { $_ -ne "" }
    foreach ($natId in $natIds) {
      Write-Host "Found NAT Gateway: $natId"
      $rtJson = Invoke-Aws ec2 @("describe-route-tables","--region",$region,"--filters","Name=route.nat-gateway-id,Values=$natId","--output","json")
      $rtObj = $null; if ($rtJson) { $rtObj = ($rtJson | ConvertFrom-Json).RouteTables }
      if ($rtObj) {
        foreach ($rtb in $rtObj) {
          foreach ($route in $rtb.Routes) {
            if ($route.NatGatewayId -eq $natId -and $route.DestinationCidrBlock) {
              Write-Host "Deleting route $($route.DestinationCidrBlock) from $($rtb.RouteTableId)..."
              Invoke-Aws ec2 @("delete-route","--region",$region,"--route-table-id",$rtb.RouteTableId,"--destination-cidr-block",$route.DestinationCidrBlock) | Out-Null
            }
          }
        }
      }
      Write-Host "Deleting NAT Gateway $natId..."
      Invoke-Aws ec2 @("delete-nat-gateway","--region",$region,"--nat-gateway-id",$natId) | Out-Null
    }
  } else { Write-Host "No NAT Gateways found." }

  Write-Host "Stopping EC2 instances..." -ForegroundColor Cyan
  $instanceIdsText = Invoke-Aws ec2 @("describe-instances","--region",$region,"--filters","Name=instance-state-name,Values=running,pending,stopping","--query","Reservations[].Instances[].InstanceId","--output","text")
  if ($instanceIdsText) {
    $instanceIds = $instanceIdsText -split "\s+" | Where-Object { $_ -ne "" }
    Write-Host "Stopping instances: $($instanceIds -join ', ')"
    Invoke-Aws ec2 @("stop-instances","--region",$region,"--instance-ids") + $instanceIds | Out-Null
  } else { Write-Host "No running EC2 instances." }

  Write-Host "Scaling Auto Scaling groups to 0..." -ForegroundColor Cyan
  try {
    $asgJson = Invoke-Aws autoscaling @("describe-auto-scaling-groups","--region",$region,"--output","json")
    $asgObj = $null; if ($asgJson) { $asgObj = ($asgJson | ConvertFrom-Json).AutoScalingGroups }
    if ($asgObj) {
      foreach ($asg in $asgObj) {
        Write-Host "ASG: $($asg.AutoScalingGroupName) desired $($asg.DesiredCapacity) -> 0"
        Invoke-Aws autoscaling @("update-auto-scaling-group","--region",$region,"--auto-scaling-group-name",$asg.AutoScalingGroupName,"--desired-capacity","0","--min-size","0","--max-size",([Math]::Max(0,$asg.MaxSize))) | Out-Null
      }
    } else { Write-Host "No Auto Scaling groups." }
  } catch { Write-Host "Auto Scaling query error in $region" }

  Write-Host "Stopping RDS instances..." -ForegroundColor Cyan
  try {
    $dbIdsText = Invoke-Aws rds @("describe-db-instances","--region",$region,"--query","DBInstances[].DBInstanceIdentifier","--output","text")
    if ($dbIdsText) {
      $dbIds = $dbIdsText -split "\s+" | Where-Object { $_ -ne "" }
      foreach ($db in $dbIds) {
        Write-Host "Stopping RDS: $db"
        try { Invoke-Aws rds @("stop-db-instance","--region",$region,"--db-instance-identifier",$db) | Out-Null } catch { Write-Host "Could not stop $db" }
      }
    } else { Write-Host "No RDS instances." }
  } catch { Write-Host "RDS query error in $region" }
}
Write-Host "Completed destructive actions across all regions." -ForegroundColor Green
