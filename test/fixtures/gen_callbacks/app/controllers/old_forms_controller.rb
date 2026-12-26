# CyberTrain's name of the action, under a parent with Rails'.
class OldFormsController < FormsController
  def new_action = render(plain: "old new")
end
