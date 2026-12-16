# `./blog touch 12`: enqueues the touch job bin/blog.rb handles, from a
# process of its own, to see which process runs jobs (README, "Deploying
# with Kamal").
desc "Enqueue a touch job for article ID (run by the worker)"
task :touch, [:id] do |_task, args|
  payload = args.fetch(:id, "0")
  id = Cybertrain::Job.enqueue("touch", payload)
  puts "enqueued touch job #{id} for article #{payload}"
end
