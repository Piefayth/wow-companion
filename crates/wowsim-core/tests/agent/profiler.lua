Enum.AddOnProfilerMetric = {LastTime=1}
C_AddOnProfiler = {IsEnabled=function() return PROFILE end, GetTopKAddOnsForMetric=function()
    assert(PROFILE)
    return {{metricValue=PEAK, addOnName="Test"}}
end}
function GetRealZoneText() return "" end
