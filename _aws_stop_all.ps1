$ErrorActionPreference = "Continue"
$Profile = "default"
$regions = (aws ec2 describe-regions --query "Regions[].RegionName" --output text --profile $Profile) -split "\s+" | Where-Object { $_ }
$summary = @()
foreach($region in $regions){
  $natDeleted = 0; $ec2Stopped = 0; $asgScaled = 0; $rdsStopTried = 0
  $natIds = (aws ec2 describe-nat-gateways --region $region --query "NatGateways[?State!='deleted'].NatGatewayId" --output text --profile $Profile) -split "\s+" | Where-Object { $_ }
  foreach($natId in $natIds){
    $rts = aws ec2 describe-route-tables --region $region --filters "Name=route.nat-gateway-id,Values=$natId" --output json --profile $Profile | ConvertFrom-Json
    foreach($rtb in $rts.RouteTables){
      foreach($route in $rtb.Routes){
        if($route.NatGatewayId -eq $natId -and $route.DestinationCidrBlock){ aws ec2 delete-route --region $region --route-table-id $rtb.RouteTableId --destination-cidr-block $route.DestinationCidrBlock --profile $Profile | Out-Null }
      }
    }
    aws ec2 delete-nat-gateway --region $region --nat-gateway-id $natId --profile $Profile | Out-Null
    $natDeleted++
  }

  $instanceIds = (aws ec2 describe-instances --region $region --filters Name=instance-state-name,Values=running,pending --query "Reservations[].Instances[].InstanceId" --output text --profile $Profile) -split "\s+" | Where-Object { $_ }
  if($instanceIds.Count -gt 0){ aws ec2 stop-instances --region $region --instance-ids $instanceIds --profile $Profile | Out-Null; $ec2Stopped = $instanceIds.Count }

  $asgNames = (aws autoscaling describe-auto-scaling-groups --region $region --query "AutoScalingGroups[].AutoScalingGroupName" --output text --profile $Profile 2>$null) -split "\s+" | Where-Object { $_ }
  foreach($asg in $asgNames){ aws autoscaling update-auto-scaling-group --region $region --auto-scaling-group-name $asg --desired-capacity 0 --min-size 0 --profile $Profile | Out-Null; $asgScaled++ }

  $dbIds = (aws rds describe-db-instances --region $region --query "DBInstances[].DBInstanceIdentifier" --output text --profile $Profile 2>$null) -split "\s+" | Where-Object { $_ }
  foreach($db in $dbIds){ try { aws rds stop-db-instance --region $region --db-instance-identifier $db --profile $Profile | Out-Null; $rdsStopTried++ } catch {} }

  $summary += [pscustomobject]@{Region=$region;NatDeleted=$natDeleted;Ec2StopRequested=$ec2Stopped;AsgScaledToZero=$asgScaled;RdsStopRequested=$rdsStopTried}
}
$summary | Sort-Object Region | Format-Table -AutoSize
$tot=[pscustomobject]@{NatDeleted=($summary|Measure-Object NatDeleted -Sum).Sum; Ec2StopRequested=($summary|Measure-Object Ec2StopRequested -Sum).Sum; AsgScaledToZero=($summary|Measure-Object AsgScaledToZero -Sum).Sum; RdsStopRequested=($summary|Measure-Object RdsStopRequested -Sum).Sum}
"TOTAL NatDeleted=$($tot.NatDeleted) Ec2StopRequested=$($tot.Ec2StopRequested) AsgScaledToZero=$($tot.AsgScaledToZero) RdsStopRequested=$($tot.RdsStopRequested)"

$out = [pscustomobject]@{
  generatedAt = (Get-Date).ToString("s")
  profile = $Profile
  totals = $tot
  regions = $summary
}
$out | ConvertTo-Json -Depth 6 | Set-Content -Path ".\_aws_stop_summary.json" -Encoding ASCII
