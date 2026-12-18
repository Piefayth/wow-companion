local tex=bar:GetStatusBarTexture()
assert(tex:IsVisible() and tex:GetWidth()==100 and tex:GetHeight()==20)
local x,y=spark:GetCenter()
assert(x==bar:GetLeft()+100 and y==select(2,bar:GetCenter()))
bar:SetValue(0)
emptyFill=tex
assert(select(2,spark:GetCenter())==y)
tex=vbar:GetStatusBarTexture()
assert(tex:IsVisible() and tex:GetHeight()==25 and tex:GetBottom()==vbar:GetBottom())
