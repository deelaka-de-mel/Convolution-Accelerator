import numpy as np
from scipy.signal import convolve2d

IMAGE = [1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25]
IMAGE = np.array(IMAGE).reshape((5,5))
weights = [-1,0,1,-2,0,2,-1,0,1]
weights = np.array(weights).reshape((3,3))

output_valid = convolve2d(IMAGE, weights, mode='valid')

print(IMAGE)

print(output_valid)

